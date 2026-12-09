; LLVM 23 spells a floating-point constant by its bits with an `f` prefix:
; a double as `f0x` and 16 hex digits, a float as `f0x` and 8 (older clangs
; wrote `0x` and the double's 16 for both). calc(10.0) is 10 * 2.5 + 1 = 26,
; and stays 26 since 26 is not above 2^63; f(0.75f) adds 0.75 * 4 = 3: 29.
@.fmt = private unnamed_addr constant [4 x i8] c"%d\0A\00", align 1
declare i32 @printf(ptr, ...)
define internal i32 @calc(double %x, float %y) {
entry:
  %a = fmul double %x, f0x4004000000000000
  %b = fadd double %a, f0x3FF0000000000000
  %big = fcmp ogt double %b, f0x43DFFFFFFFFFFFFF
  %c = select i1 %big, double f0x0000000000000000, double %b
  %yy = fmul float %y, f0x40800000
  %ye = fpext float %yy to double
  %d = fadd double %c, %ye
  %i = fptosi double %d to i32
  ret i32 %i
}
define i32 @main() {
entry:
  %r = call i32 @calc(double f0x4024000000000000, float f0x3F400000)
  %x = call i32 (ptr, ...) @printf(ptr @.fmt, i32 %r)
  ret i32 0
}
