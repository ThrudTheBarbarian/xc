// tlsshim.c — thin, reusable Mbed TLS wrapper for the xtc TLS module.
//
// xtc binds to these small functions (see xttls.xc) rather than to Mbed TLS's
// large, version-churning structs: the shim owns the structs (correct sizeof
// from the real headers) and hands xtc opaque handles. Server AND client, so
// both blewit (server) and the XG web-client link the same module.
//
// Built against Mbed TLS 4.x: the RNG comes from PSA (psa_crypto_init()), so
// there is no ctr_drbg/entropy plumbing or mbedtls_ssl_conf_rng().
#include <mbedtls/ssl.h>
#include <mbedtls/x509_crt.h>
#include <mbedtls/pk.h>
#include <mbedtls/net_sockets.h>
#include <psa/crypto.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#include <wincrypt.h>
#endif

#if defined(_WIN32) && defined(MBEDTLS_THREADING_ALT)
// The PSA core's mutexes on win64 (tls_win64_config.h): SRW locks and
// condition variables, which Windows has without an extra DLL. Mbed TLS
// unlocks from the locking thread and never locks twice, so an exclusive SRW
// lock is enough. mbedtls_platform_mutex_t is one pointer, as an SRWLOCK is.
#include <mbedtls/threading.h>
static int xt_mutex_init(mbedtls_platform_mutex_t *m) { InitializeSRWLock((PSRWLOCK)m); return 0; }
static void xt_mutex_destroy(mbedtls_platform_mutex_t *m) { (void)m; }
static int xt_mutex_lock(mbedtls_platform_mutex_t *m) { AcquireSRWLockExclusive((PSRWLOCK)m); return 0; }
static int xt_mutex_unlock(mbedtls_platform_mutex_t *m) { ReleaseSRWLockExclusive((PSRWLOCK)m); return 0; }
static int xt_cond_init(mbedtls_platform_condition_variable_t *c) { InitializeConditionVariable((PCONDITION_VARIABLE)c); return 0; }
static void xt_cond_destroy(mbedtls_platform_condition_variable_t *c) { (void)c; }
static int xt_cond_signal(mbedtls_platform_condition_variable_t *c) { WakeConditionVariable((PCONDITION_VARIABLE)c); return 0; }
static int xt_cond_broadcast(mbedtls_platform_condition_variable_t *c) { WakeAllConditionVariable((PCONDITION_VARIABLE)c); return 0; }
static int xt_cond_wait(mbedtls_platform_condition_variable_t *c, mbedtls_platform_mutex_t *m) {
    return SleepConditionVariableSRW((PCONDITION_VARIABLE)c, (PSRWLOCK)m, INFINITE, 0) ? 0 : MBEDTLS_ERR_THREADING_USAGE_ERROR;
}
#endif

static int g_psa = 0;
static int ensure_psa(void) {
    if (!g_psa) {
#if defined(_WIN32) && defined(MBEDTLS_THREADING_ALT)
        // Before any other Mbed TLS call, once: the first TLS object a
        // program makes, on its main thread.
        mbedtls_threading_set_alt(xt_mutex_init, xt_mutex_destroy, xt_mutex_lock, xt_mutex_unlock,
                                  xt_cond_init, xt_cond_destroy, xt_cond_signal, xt_cond_broadcast,
                                  xt_cond_wait);
#endif
        if (psa_crypto_init() != PSA_SUCCESS) return -1;
        g_psa = 1;
    }
    return 0;
}

// ---- server context (one per listener) ----
typedef struct {
    mbedtls_ssl_config conf;
    mbedtls_x509_crt   cert;
    mbedtls_pk_context key;
} xt_tls_server;

void *xt_tls_server_new(const char *cert_path, const char *key_path) {
    if (ensure_psa()) return NULL;
    xt_tls_server *s = calloc(1, sizeof(*s));
    if (!s) return NULL;
    mbedtls_ssl_config_init(&s->conf);
    mbedtls_x509_crt_init(&s->cert);
    mbedtls_pk_init(&s->key);
    if (mbedtls_x509_crt_parse_file(&s->cert, cert_path) != 0) goto fail;
    if (mbedtls_pk_parse_keyfile(&s->key, key_path, NULL) != 0) goto fail;
    if (mbedtls_ssl_config_defaults(&s->conf, MBEDTLS_SSL_IS_SERVER,
            MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT) != 0) goto fail;
    if (mbedtls_ssl_conf_own_cert(&s->conf, &s->cert, &s->key) != 0) goto fail;
    return s;
fail:
    mbedtls_pk_free(&s->key); mbedtls_x509_crt_free(&s->cert);
    mbedtls_ssl_config_free(&s->conf); free(s);
    return NULL;
}

// ---- client context (one, reusable across connections) ----
typedef struct {
    mbedtls_ssl_config conf;
    mbedtls_x509_crt   ca;
    int                have_ca;
    int                system;   // verifies against the system's roots (xt_tls_client_new_system)
} xt_tls_client;

static xt_tls_client *client_alloc(void) {
    if (ensure_psa()) return NULL;
    xt_tls_client *c = calloc(1, sizeof(*c));
    if (!c) return NULL;
    mbedtls_ssl_config_init(&c->conf);
    mbedtls_x509_crt_init(&c->ca);
    if (mbedtls_ssl_config_defaults(&c->conf, MBEDTLS_SSL_IS_CLIENT,
            MBEDTLS_SSL_TRANSPORT_STREAM, MBEDTLS_SSL_PRESET_DEFAULT) != 0) {
        mbedtls_ssl_config_free(&c->conf);
        free(c);
        return NULL;
    }
    return c;
}

static void *client_verify(xt_tls_client *c) {
    mbedtls_ssl_conf_ca_chain(&c->conf, &c->ca, NULL);
    mbedtls_ssl_conf_authmode(&c->conf, MBEDTLS_SSL_VERIFY_REQUIRED);
    c->have_ca = 1;
    return c;
}

static void *client_fail(xt_tls_client *c) {
    mbedtls_x509_crt_free(&c->ca);
    mbedtls_ssl_config_free(&c->conf);
    free(c);
    return NULL;
}

// ca_path may be NULL. With no CA the spike accepts any certificate
// (VERIFY_NONE) — a production client MUST pass a CA bundle so verification is
// REQUIRED. TODO: expose verify mode + hostname checking.
void *xt_tls_client_new(const char *ca_path) {
    xt_tls_client *c = client_alloc();
    if (!c) return NULL;
    if (ca_path) {
        // A CA was requested. If it can't be loaded, FAIL — never silently
        // downgrade to no verification (that would MITM-expose the caller who
        // asked for verification, e.g. blewit's agemin status check).
        if (mbedtls_x509_crt_parse_file(&c->ca, ca_path) != 0)
            return client_fail(c);
        return client_verify(c);
    }
    // Explicit null CA = accept any cert (dev/spike only).
    mbedtls_ssl_conf_authmode(&c->conf, MBEDTLS_SSL_VERIFY_NONE);
    return c;
}

// A client verifying against the operating system's trusted roots, where the
// system keeps them somewhere other than a PEM file: on Windows, the
// certificate store's ROOT collection. NULL elsewhere, and NULL when the store
// yields no certificate, so a caller can fall back to a bundle.
void *xt_tls_client_new_system(void) {
#ifdef _WIN32
    xt_tls_client *c = client_alloc();
    if (!c) return NULL;
    int n = 0;
    HCERTSTORE st = CertOpenSystemStoreA(0, "ROOT");
    if (st) {
        PCCERT_CONTEXT cx = NULL;
        while ((cx = CertEnumCertificatesInStore(st, cx)) != NULL)
            if (mbedtls_x509_crt_parse_der(&c->ca, cx->pbCertEncoded, cx->cbCertEncoded) == 0)
                n++;
        CertCloseStore(st, 0);
    }
    if (n == 0)
        return client_fail(c);
    c->system = 1;
    return client_verify(c);
#else
    return NULL;
#endif
}

// ---- a live TLS connection (server- or client-side) ----
typedef struct {
    mbedtls_ssl_context ssl;
    mbedtls_net_context net;
#ifdef _WIN32
    char     host[256];   // the name a system client's chain is checked for
    uint32_t others;      // faults other than an unknown root, over the chain
    int      untrusted;   // some certificate's only fault was an unknown root
#endif
} xt_tls_conn;

#ifdef _WIN32
// Windows fills its ROOT store lazily (automatic root update): a root the
// machine has not needed yet is not there, so the copy a system client took
// at start-up can lack the root a server's chain ends in (#1056). Windows'
// chain engine fetches it, so a chain whose only fault is an unknown root is
// built and checked by Windows, for this host name and for a server; any
// other fault (wrong name, expired, bad signature) is still refused.
static int win_chain_ok(mbedtls_x509_crt *leaf, const char *host) {
    WCHAR wh[256];
    if (MultiByteToWideChar(CP_UTF8, 0, host, -1, wh, 256) == 0) return 0;
    HCERTSTORE mem = CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, 0, NULL);
    if (!mem) return 0;
    PCCERT_CONTEXT lc = NULL;
    int ok = 0;
    for (mbedtls_x509_crt *c = leaf; c != NULL && c->raw.p != NULL; c = c->next)
        if (!CertAddEncodedCertificateToStore(mem, X509_ASN_ENCODING, c->raw.p, (DWORD)c->raw.len,
                                              CERT_STORE_ADD_ALWAYS, c == leaf ? &lc : NULL))
            goto out;
    if (lc) {
        char *usage[1] = { szOID_PKIX_KP_SERVER_AUTH };
        CERT_CHAIN_PARA cp;
        memset(&cp, 0, sizeof(cp));
        cp.cbSize = sizeof(cp);
        cp.RequestedUsage.dwType = USAGE_MATCH_TYPE_AND;
        cp.RequestedUsage.Usage.cUsageIdentifier = 1;
        cp.RequestedUsage.Usage.rgpszUsageIdentifier = usage;
        PCCERT_CHAIN_CONTEXT chain = NULL;
        if (CertGetCertificateChain(NULL, lc, NULL, mem, &cp, 0, NULL, &chain)) {
            SSL_EXTRA_CERT_CHAIN_POLICY_PARA ssl;
            memset(&ssl, 0, sizeof(ssl));
            ssl.cbSize = sizeof(ssl);
            ssl.dwAuthType = AUTHTYPE_SERVER;
            ssl.pwszServerName = wh;
            CERT_CHAIN_POLICY_PARA pp;
            memset(&pp, 0, sizeof(pp));
            pp.cbSize = sizeof(pp);
            pp.pvExtraPolicyPara = &ssl;
            CERT_CHAIN_POLICY_STATUS st;
            memset(&st, 0, sizeof(st));
            st.cbSize = sizeof(st);
            ok = CertVerifyCertificateChainPolicy(CERT_CHAIN_POLICY_SSL, chain, &pp, &st) && st.dwError == 0;
            CertFreeCertificateChain(chain);
        }
        CertFreeCertificateContext(lc);
    }
out:
    CertCloseStore(mem, 0);
    return ok;
}

// Mbed TLS's check of each certificate, the root-most first and the leaf
// last. An unknown root is let through here only when it is the chain's one
// fault and Windows accepts the chain at the leaf.
static int win_verify(void *p, mbedtls_x509_crt *crt, int depth, uint32_t *flags) {
    xt_tls_conn *co = p;
    if (*flags & MBEDTLS_X509_BADCERT_NOT_TRUSTED) {
        co->untrusted = 1;
        *flags &= ~(uint32_t)MBEDTLS_X509_BADCERT_NOT_TRUSTED;
    }
    co->others |= *flags;
    if (depth == 0 && co->untrusted)
        if (co->others != 0 || co->host[0] == 0 || !win_chain_ok(crt, co->host))
            *flags |= MBEDTLS_X509_BADCERT_NOT_TRUSTED;
    return 0;
}
#endif

// Allocate a connection + wire the BIO, but DON'T handshake. Shared by the
// blocking and non-blocking entry points. `sys` is a system client
// (xt_tls_client_new_system).
static xt_tls_conn *conn_alloc(mbedtls_ssl_config *conf, int fd, const char *hostname, int sys) {
    xt_tls_conn *co = calloc(1, sizeof(*co));
    if (!co) return NULL;
    mbedtls_ssl_init(&co->ssl);
    mbedtls_net_init(&co->net);
    co->net.fd = fd;
    if (mbedtls_ssl_setup(&co->ssl, conf) != 0) { free(co); return NULL; }
    if (hostname) mbedtls_ssl_set_hostname(&co->ssl, hostname);
#ifdef _WIN32
    if (sys) {
        if (hostname && strlen(hostname) < sizeof(co->host))
            strcpy(co->host, hostname);
        mbedtls_ssl_set_verify(&co->ssl, win_verify, co);
    }
#else
    (void)sys;
#endif
    mbedtls_ssl_set_bio(&co->ssl, &co->net, mbedtls_net_send, mbedtls_net_recv, NULL);
    return co;
}

static void *conn_setup(mbedtls_ssl_config *conf, int fd, const char *hostname, int sys) {
    xt_tls_conn *co = conn_alloc(conf, fd, hostname, sys);
    if (!co) return NULL;
    int r;
    while ((r = mbedtls_ssl_handshake(&co->ssl)) != 0) {
        if (r != MBEDTLS_ERR_SSL_WANT_READ && r != MBEDTLS_ERR_SSL_WANT_WRITE) {
            mbedtls_ssl_free(&co->ssl); free(co); return NULL;
        }
    }
    return co;
}

// ---- blocking API (simple callers; blocking socket) ----
void *xt_tls_accept(void *server, int fd) {
    return conn_setup(&((xt_tls_server *)server)->conf, fd, NULL, 0);
}
void *xt_tls_connect(void *client, int fd, const char *hostname) {
    xt_tls_client *c = client;
    return conn_setup(&c->conf, fd, hostname, c->system);
}

// ---- non-blocking API (event loops; the socket must be O_NONBLOCK) ----
// Create a connection WITHOUT handshaking; drive it with xt_tls_handshake on
// each readable/writable event until it returns 0.
void *xt_tls_wrap_server(void *server, int fd) {
    return conn_alloc(&((xt_tls_server *)server)->conf, fd, NULL, 0);
}
void *xt_tls_wrap_client(void *client, int fd, const char *hostname) {
    xt_tls_client *c = client;
    return conn_alloc(&c->conf, fd, hostname, c->system);
}
// 0 = handshake complete; 1 = want read; 2 = want write; -1 = error.
int xt_tls_handshake(void *conn) {
    int r = mbedtls_ssl_handshake(&((xt_tls_conn *)conn)->ssl);
    if (r == 0) return 0;
    if (r == MBEDTLS_ERR_SSL_WANT_READ)  return 1;
    if (r == MBEDTLS_ERR_SSL_WANT_WRITE) return 2;
    return -1;
}
// >0 = bytes; 0 = clean close; -1 = error; -2 = want read; -3 = want write.
// TLS 1.3: a server sends a post-handshake NewSessionTicket; mbedtls surfaces it
// from ssl_read so the app could save it for resumption. We don't resume — the
// ticket is consumed, loop on to the next record (app data or WANT_READ).
int xt_tls_recv(void *conn, unsigned char *buf, int len) {
    mbedtls_ssl_context *ssl = &((xt_tls_conn *)conn)->ssl;
    int r;
    do { r = mbedtls_ssl_read(ssl, buf, len); }
    while (r == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET);
    if (r >= 0) return r;
    if (r == MBEDTLS_ERR_SSL_WANT_READ)  return -2;
    if (r == MBEDTLS_ERR_SSL_WANT_WRITE) return -3;
    if (r == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY) return 0;
    return -1;
}
// >0 = bytes accepted; -1 = error; -2 = want read; -3 = want write.
int xt_tls_send(void *conn, const unsigned char *buf, int len) {
    int r = mbedtls_ssl_write(&((xt_tls_conn *)conn)->ssl, buf, len);
    if (r >= 0) return r;
    if (r == MBEDTLS_ERR_SSL_WANT_READ)  return -2;
    if (r == MBEDTLS_ERR_SSL_WANT_WRITE) return -3;
    return -1;
}

// >0 = bytes; 0 = clean close; <0 = error.
int xt_tls_read(void *conn, unsigned char *buf, int len) {
    xt_tls_conn *co = conn; int r;
    do { r = mbedtls_ssl_read(&co->ssl, buf, len); }
    while (r == MBEDTLS_ERR_SSL_WANT_READ || r == MBEDTLS_ERR_SSL_WANT_WRITE
           || r == MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET);   // TLS 1.3: skip post-handshake tickets
    return r;
}
// Writes all `len` bytes (blocking). Returns len, or <0 on error.
int xt_tls_write(void *conn, const unsigned char *buf, int len) {
    xt_tls_conn *co = conn; int r, off = 0;
    while (off < len) {
        r = mbedtls_ssl_write(&co->ssl, buf + off, len - off);
        if (r == MBEDTLS_ERR_SSL_WANT_READ || r == MBEDTLS_ERR_SSL_WANT_WRITE) continue;
        if (r <= 0) return r;
        off += r;
    }
    return off;
}
// ---- the par worker daemon (xcd): its own certificate, and a client that
// pins the peer's fingerprint rather than verifying a chain ----
#include <mbedtls/x509_crt.h>
#include <stdio.h>
#ifndef _WIN32
#include <sys/stat.h>
#endif
static int write_whole(const char *path, const unsigned char *buf, size_t n, int private) {
    FILE *f = fopen(path, "wb");
    if (!f) return -1;
    int ok = fwrite(buf, 1, n, f) == n;
    fclose(f);
#ifndef _WIN32
    if (private) chmod(path, 0600);
#else
    (void)private;
#endif
    return ok ? 0 : -1;
}
// A self-signed certificate (EC P-256, SHA-256, twenty years) and its key,
// written as PEM to the two paths; the key file is private to the user.
// 0 on success.
int xt_tls_make_self_signed(const char *cert_path, const char *key_path, const char *cn) {
    if (ensure_psa()) return -1;
    psa_key_attributes_t attr = PSA_KEY_ATTRIBUTES_INIT;
    psa_set_key_type(&attr, PSA_KEY_TYPE_ECC_KEY_PAIR(PSA_ECC_FAMILY_SECP_R1));
    psa_set_key_bits(&attr, 256);
    psa_set_key_usage_flags(&attr, PSA_KEY_USAGE_SIGN_HASH | PSA_KEY_USAGE_SIGN_MESSAGE | PSA_KEY_USAGE_EXPORT);
    psa_set_key_algorithm(&attr, PSA_ALG_ECDSA(PSA_ALG_SHA_256));
    mbedtls_svc_key_id_t id = MBEDTLS_SVC_KEY_ID_INIT;
    if (psa_generate_key(&attr, &id) != PSA_SUCCESS) return -1;
    mbedtls_pk_context pk;
    mbedtls_pk_init(&pk);
    int rc = -1;
    mbedtls_x509write_cert crt;
    mbedtls_x509write_crt_init(&crt);
    unsigned char *buf = malloc(8192);
    if (!buf) goto out;
    if (mbedtls_pk_copy_from_psa(id, &pk) != 0) goto out;
    char name[256];
    snprintf(name, sizeof name, "CN=%s", cn && cn[0] ? cn : "xcd");
    unsigned char serial[16];
    if (psa_generate_random(serial, sizeof serial) != PSA_SUCCESS) goto out;
    serial[0] &= 0x7f;
    mbedtls_x509write_crt_set_version(&crt, MBEDTLS_X509_CRT_VERSION_3);
    mbedtls_x509write_crt_set_md_alg(&crt, MBEDTLS_MD_SHA256);
    mbedtls_x509write_crt_set_subject_key(&crt, &pk);
    mbedtls_x509write_crt_set_issuer_key(&crt, &pk);
    if (mbedtls_x509write_crt_set_subject_name(&crt, name) != 0) goto out;
    if (mbedtls_x509write_crt_set_issuer_name(&crt, name) != 0) goto out;
    if (mbedtls_x509write_crt_set_serial_raw(&crt, serial, sizeof serial) != 0) goto out;
    if (mbedtls_x509write_crt_set_validity(&crt, "20260101000000", "20460101000000") != 0) goto out;
    if (mbedtls_x509write_crt_set_basic_constraints(&crt, 0, -1) != 0) goto out;
    if (mbedtls_x509write_crt_pem(&crt, buf, 8192) != 0) goto out;
    if (write_whole(cert_path, buf, strlen((char *)buf), 0) != 0) goto out;
    if (mbedtls_pk_write_key_pem(&pk, buf, 8192) != 0) goto out;
    if (write_whole(key_path, buf, strlen((char *)buf), 1) != 0) goto out;
    rc = 0;
out:
    if (buf) { memset(buf, 0, 8192); free(buf); }
    mbedtls_x509write_crt_free(&crt);
    mbedtls_pk_free(&pk);
    psa_destroy_key(id);
    return rc;
}
// The SHA-256 of the peer's certificate (DER), 32 bytes; -1 when the peer
// sent none.
int xt_tls_peer_fingerprint(void *conn, unsigned char *out32) {
    const mbedtls_x509_crt *c = mbedtls_ssl_get_peer_cert(&((xt_tls_conn *)conn)->ssl);
    if (!c || !c->raw.p) return -1;
    size_t n = 0;
    if (psa_hash_compute(PSA_ALG_SHA_256, c->raw.p, c->raw.len, out32, 32, &n) != PSA_SUCCESS || n != 32)
        return -1;
    return 0;
}
// Plaintext bytes already decrypted and waiting inside the connection: a
// caller polling the socket must read these first, the socket says nothing
// about them.
int xt_tls_pending(void *conn) {
    return (int)mbedtls_ssl_get_bytes_avail(&((xt_tls_conn *)conn)->ssl);
}
void xt_tls_close(void *conn) {
    xt_tls_conn *co = conn;
    mbedtls_ssl_close_notify(&co->ssl);
    mbedtls_ssl_free(&co->ssl);
    free(co);   // the fd is owned by the caller (xtc closes it)
}
