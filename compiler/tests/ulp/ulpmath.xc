// ulpmath.xc — the library the ulp measurement tool (ulpcheck.c) links
// against: Math.exp, Math.ln, Math.pow, Math.tanh, Math.sin, Math.cos,
// Math.atan and Math.atan2 (float and double) as plain C functions, built
// with --emit-lib. See run.sh.
#import "Math.xc"

float xc_ulp_expf(float x) { return Math.exp(x); }
float xc_ulp_lnf(float x) { return Math.ln(x); }
float xc_ulp_tanhf(float x) { return Math.tanh(x); }
float xc_ulp_powf(float x, float y) { return Math.pow(x, y); }

double xc_ulp_exp(double x) { return Math.exp(x); }
double xc_ulp_ln(double x) { return Math.ln(x); }
double xc_ulp_tanh(double x) { return Math.tanh(x); }
double xc_ulp_pow(double x, double y) { return Math.pow(x, y); }

float xc_ulp_sinf(float x) { return Math.sin(x); }
float xc_ulp_cosf(float x) { return Math.cos(x); }
float xc_ulp_atanf(float x) { return Math.atan(x); }
float xc_ulp_atan2f(float y, float x) { return Math.atan2(y, x); }

double xc_ulp_sin(double x) { return Math.sin(x); }
double xc_ulp_cos(double x) { return Math.cos(x); }
double xc_ulp_atan(double x) { return Math.atan(x); }
double xc_ulp_atan2(double y, double x) { return Math.atan2(y, x); }
