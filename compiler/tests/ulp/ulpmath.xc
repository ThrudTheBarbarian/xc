// ulpmath.xc — the library the ulp measurement tool (ulpcheck.c) links
// against: Math.exp, Math.ln, Math.pow and Math.tanh (float and double) as
// plain C functions, built with --emit-lib. See run.sh.
#import "Math.xc"

float xc_ulp_expf(float x) { return Math.exp(x); }
float xc_ulp_lnf(float x) { return Math.ln(x); }
float xc_ulp_tanhf(float x) { return Math.tanh(x); }
float xc_ulp_powf(float x, float y) { return Math.pow(x, y); }

double xc_ulp_exp(double x) { return Math.exp(x); }
double xc_ulp_ln(double x) { return Math.ln(x); }
double xc_ulp_tanh(double x) { return Math.tanh(x); }
double xc_ulp_pow(double x, double y) { return Math.pow(x, y); }
