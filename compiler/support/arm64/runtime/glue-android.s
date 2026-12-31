// glue-android.s — the NativeActivity entry point, as assembly.
// GENERATED from android-glue.c by gen-glue-android.sh — do not hand-edit.
//
// Checked in so `-A android --emit-apk` needs no NDK clang: XAArm64Assembler
// assembles this like any other text. Read android-glue.c for what it does and
// why it is not the NDK's android_native_app_glue.c.
//
// Exports ANativeActivity_onCreate, which is what the framework dlsym()s out
// of the packaged library. When an APK is built with IPC options it also
// exports the JNI entry points of the bootstrap classes (XcIPC, XcIPCService).
// Imports (bionic): libc.so for pipe/dup2/pthread/stdio, liblog.so for
// __android_log_write, libandroid.so for ANativeActivity_finish, libdl.so for
// the libbinder_ndk lookup.
	.text
	.file	"android-glue.c"
	.globl	xt_android_make_connection      // -- Begin function xt_android_make_connection
	.p2align	2
	.type	xt_android_make_connection,@function
xt_android_make_connection:             // @xt_android_make_connection
// %bb.0:
	str	x30, [sp, #-64]!                // 8-byte Folded Spill
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	adrp	x23, gVm
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	mov	w21, w0
	ldr	x0, [x23, :lo12:gVm]
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB0_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w24, ne
	cbz	w0, .Lglue_BB0_7
// %bb.2:
	ldr	x0, [x23, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB0_7
.Lglue_BB0_3:
	mov	w24, wzr
	mov	x19, xzr
	cbz	x19, .Lglue_BB0_8
.Lglue_BB0_4:
	mov	x0, x19
	bl	xt_helper
	mov	x20, x0
	cbz	x0, .Lglue_BB0_9
// %bb.5:
	ldr	x8, [x19]
	adrp	x2, .Lglue_.str
	add	x2, x2, :lo12:.Lglue_.str
	adrp	x3, .Lglue_.str.1
	add	x3, x3, :lo12:.Lglue_.str.1
	mov	x0, x19
	ldr	x8, [x8, #904]
	mov	x1, x20
	blr	x8
	mov	x2, x0
	cbz	x2, .Lglue_BB0_10
.Lglue_BB0_6:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	mov	w3, w21
	ldr	x8, [x8, #912]
	blr	x8
	mov	x22, x0
	b	.Lglue_BB0_11
.Lglue_BB0_7:
	ldr	x19, [sp, #8]
	cbnz	x19, .Lglue_BB0_4
.Lglue_BB0_8:
	mov	x21, xzr
	b	.Lglue_BB0_20
.Lglue_BB0_9:
	mov	x2, xzr
	cbnz	x2, .Lglue_BB0_6
.Lglue_BB0_10:
	mov	x22, xzr
.Lglue_BB0_11:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB0_13
// %bb.12:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #136]
	blr	x8
	mov	x22, xzr
.Lglue_BB0_13:
	cbz	x22, .Lglue_BB0_21
// %bb.14:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x22
	ldr	x8, [x8, #168]
	blr	x8
	mov	x21, x0
	cbz	x22, .Lglue_BB0_16
.Lglue_BB0_15:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB0_16:
	cbz	x20, .Lglue_BB0_18
// %bb.17:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB0_18:
	ldr	x0, [x23, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w24, eq
	cmp	w8, #1
	b.ne	.Lglue_BB0_20
// %bb.19:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB0_20:
	mov	x0, x21
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	ret
.Lglue_BB0_21:
	mov	x21, xzr
	cbnz	x22, .Lglue_BB0_15
	b	.Lglue_BB0_16
.Lglue_func_end0:
	.size	xt_android_make_connection, .Lglue_func_end0-xt_android_make_connection
                                        // -- End function
	.p2align	2                               // -- Begin function xt_helper
	.type	xt_helper,@function
xt_helper:                              // @xt_helper
// %bb.0:
	stp	x30, x25, [sp, #-64]!           // 16-byte Folded Spill
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	adrp	x21, gCtx
	ldr	x1, [x21, :lo12:gCtx]
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	cbz	x1, .Lglue_BB1_7
// %bb.1:
	ldr	x8, [x0]
	mov	x19, x0
	ldr	x8, [x8, #248]
	blr	x8
	cbz	x0, .Lglue_BB1_7
// %bb.2:
	ldr	x8, [x19]
	mov	x20, x0
	adrp	x2, .Lglue_.str.16
	add	x2, x2, :lo12:.Lglue_.str.16
	adrp	x3, .Lglue_.str.17
	add	x3, x3, :lo12:.Lglue_.str.17
	ldr	x8, [x8, #264]
	mov	x0, x19
	mov	x1, x20
	blr	x8
	cbz	x0, .Lglue_BB1_8
// %bb.3:
	ldr	x8, [x19]
	ldr	x1, [x21, :lo12:gCtx]
	mov	x2, x0
	mov	x0, x19
	ldr	x8, [x8, #272]
	blr	x8
	mov	x21, x0
	cbz	x21, .Lglue_BB1_9
.Lglue_BB1_4:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x21
	ldr	x8, [x8, #248]
	blr	x8
	mov	x22, x0
	cbz	x22, .Lglue_BB1_10
.Lglue_BB1_5:
	ldr	x8, [x19]
	adrp	x2, .Lglue_.str.18
	add	x2, x2, :lo12:.Lglue_.str.18
	adrp	x3, .Lglue_.str.19
	add	x3, x3, :lo12:.Lglue_.str.19
	mov	x0, x19
	ldr	x8, [x8, #264]
	mov	x1, x22
	blr	x8
	mov	x25, x0
	cbz	x25, .Lglue_BB1_11
.Lglue_BB1_6:
	ldr	x8, [x19]
	adrp	x1, .Lglue_.str.20
	add	x1, x1, :lo12:.Lglue_.str.20
	mov	x0, x19
	ldr	x8, [x8, #1336]
	blr	x8
	mov	x24, x0
	mov	x23, xzr
	cbnz	x25, .Lglue_BB1_12
	b	.Lglue_BB1_14
.Lglue_BB1_7:
	mov	x23, xzr
	b	.Lglue_BB1_23
.Lglue_BB1_8:
	mov	x21, xzr
	cbnz	x21, .Lglue_BB1_4
.Lglue_BB1_9:
	mov	x22, xzr
	cbnz	x22, .Lglue_BB1_5
.Lglue_BB1_10:
	mov	x25, xzr
	cbnz	x25, .Lglue_BB1_6
.Lglue_BB1_11:
	mov	x24, xzr
	mov	x23, xzr
	cbz	x25, .Lglue_BB1_14
.Lglue_BB1_12:
	cbz	x24, .Lglue_BB1_14
// %bb.13:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x21
	mov	x2, x25
	mov	x3, x24
	ldr	x8, [x8, #272]
	blr	x8
	mov	x23, x0
.Lglue_BB1_14:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB1_16
// %bb.15:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #136]
	blr	x8
	mov	x23, xzr
.Lglue_BB1_16:
	cbz	x24, .Lglue_BB1_18
// %bb.17:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x24
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB1_18:
	cbz	x22, .Lglue_BB1_20
// %bb.19:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB1_20:
	cbz	x21, .Lglue_BB1_22
// %bb.21:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x21
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB1_22:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB1_23:
	mov	x0, x23
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x25, [sp], #64             // 16-byte Folded Reload
	ret
.Lglue_func_end1:
	.size	xt_helper, .Lglue_func_end1-xt_helper
                                        // -- End function
	.globl	xt_android_drop                 // -- Begin function xt_android_drop
	.p2align	2
	.type	xt_android_drop,@function
xt_android_drop:                        // @xt_android_drop
// %bb.0:
	sub	sp, sp, #48
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	adrp	x20, gVm
	mov	x19, x0
	ldr	x0, [x20, :lo12:gVm]
	stp	x30, x21, [sp, #16]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB2_5
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w21, ne
	cbz	w0, .Lglue_BB2_4
// %bb.2:
	ldr	x0, [x20, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB2_4
// %bb.3:
	mov	w21, wzr
	mov	x0, xzr
	cbnz	x19, .Lglue_BB2_6
	b	.Lglue_BB2_8
.Lglue_BB2_4:
	ldr	x0, [sp, #8]
	cbnz	x19, .Lglue_BB2_6
	b	.Lglue_BB2_8
.Lglue_BB2_5:
	mov	w21, wzr
	cbz	x19, .Lglue_BB2_8
.Lglue_BB2_6:
	cbz	x0, .Lglue_BB2_8
// %bb.7:
	ldr	x8, [x0]
	mov	x1, x19
	ldr	x8, [x8, #176]
	blr	x8
.Lglue_BB2_8:
	ldr	x0, [x20, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w21, eq
	cmp	w8, #1
	b.ne	.Lglue_BB2_10
// %bb.9:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB2_10:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x21, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #48
	ret
.Lglue_func_end2:
	.size	xt_android_drop, .Lglue_func_end2-xt_android_drop
                                        // -- End function
	.globl	xt_android_bind                 // -- Begin function xt_android_bind
	.p2align	2
	.type	xt_android_bind,@function
xt_android_bind:                        // @xt_android_bind
// %bb.0:
	sub	sp, sp, #96
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	adrp	x25, gVm
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	mov	x20, x0
	ldr	x0, [x25, :lo12:gVm]
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	mov	x22, x1
	stp	x30, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB3_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w26, ne
	cbz	w0, .Lglue_BB3_4
// %bb.2:
	ldr	x0, [x25, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB3_4
.Lglue_BB3_3:
	mov	w26, wzr
	mov	x19, xzr
	cbnz	x22, .Lglue_BB3_5
	b	.Lglue_BB3_11
.Lglue_BB3_4:
	ldr	x19, [sp, #8]
	cbz	x22, .Lglue_BB3_11
.Lglue_BB3_5:
	cbz	x20, .Lglue_BB3_11
// %bb.6:
	cbz	x19, .Lglue_BB3_11
// %bb.7:
	adrp	x27, gCtx
	ldr	x8, [x27, :lo12:gCtx]
	cbz	x8, .Lglue_BB3_11
// %bb.8:
	mov	x0, x19
	bl	xt_helper
	mov	x21, x0
	cbz	x0, .Lglue_BB3_12
// %bb.9:
	ldr	x8, [x19]
	adrp	x2, .Lglue_.str.2
	add	x2, x2, :lo12:.Lglue_.str.2
	adrp	x3, .Lglue_.str.3
	add	x3, x3, :lo12:.Lglue_.str.3
	mov	x0, x19
	ldr	x8, [x8, #904]
	mov	x1, x21
	blr	x8
	mov	x24, x0
	cbz	x24, .Lglue_BB3_13
.Lglue_BB3_10:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x22
	ldr	x8, [x8, #1336]
	blr	x8
	mov	x23, x0
	mov	w22, wzr
	cbnz	x24, .Lglue_BB3_14
	b	.Lglue_BB3_16
.Lglue_BB3_11:
	ldr	x0, [x25, :lo12:gVm]
	mov	w22, wzr
	cmp	x0, #0
	csel	w8, wzr, w26, eq
	tbnz	w8, #0, .Lglue_BB3_23
	b	.Lglue_BB3_24
.Lglue_BB3_12:
	mov	x24, xzr
	cbnz	x24, .Lglue_BB3_10
.Lglue_BB3_13:
	mov	x23, xzr
	mov	w22, wzr
	cbz	x24, .Lglue_BB3_16
.Lglue_BB3_14:
	cbz	x23, .Lglue_BB3_16
// %bb.15:
	ldr	x8, [x19]
	ldr	x3, [x27, :lo12:gCtx]
	mov	x0, x19
	mov	x1, x21
	mov	x2, x24
	mov	x4, x20
	ldr	x8, [x8, #1032]
	mov	x5, x23
	blr	x8
	mov	w22, w0
.Lglue_BB3_16:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB3_18
// %bb.17:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #136]
	blr	x8
	mov	w22, wzr
.Lglue_BB3_18:
	cbz	x23, .Lglue_BB3_20
// %bb.19:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x23
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB3_20:
	cbz	x21, .Lglue_BB3_22
// %bb.21:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x21
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB3_22:
	ldr	x0, [x25, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w26, eq
	cmp	w8, #1
	b.ne	.Lglue_BB3_24
.Lglue_BB3_23:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB3_24:
	mov	w0, w22
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x27, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #96
	ret
.Lglue_func_end3:
	.size	xt_android_bind, .Lglue_func_end3-xt_android_bind
                                        // -- End function
	.globl	xt_android_unbind               // -- Begin function xt_android_unbind
	.p2align	2
	.type	xt_android_unbind,@function
xt_android_unbind:                      // @xt_android_unbind
// %bb.0:
	str	x30, [sp, #-64]!                // 8-byte Folded Spill
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	adrp	x22, gVm
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	mov	x19, x0
	ldr	x0, [x22, :lo12:gVm]
	stp	x24, x23, [sp, #16]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB4_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w23, ne
	cbz	w0, .Lglue_BB4_4
// %bb.2:
	ldr	x0, [x22, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB4_4
.Lglue_BB4_3:
	mov	w23, wzr
	mov	x20, xzr
	cbnz	x19, .Lglue_BB4_5
	b	.Lglue_BB4_14
.Lglue_BB4_4:
	ldr	x20, [sp, #8]
	cbz	x19, .Lglue_BB4_14
.Lglue_BB4_5:
	cbz	x20, .Lglue_BB4_14
// %bb.6:
	adrp	x24, gCtx
	ldr	x8, [x24, :lo12:gCtx]
	cbz	x8, .Lglue_BB4_14
// %bb.7:
	mov	x0, x20
	bl	xt_helper
	mov	x21, x0
	cbz	x0, .Lglue_BB4_17
// %bb.8:
	ldr	x8, [x20]
	adrp	x2, .Lglue_.str.4
	add	x2, x2, :lo12:.Lglue_.str.4
	adrp	x3, .Lglue_.str.5
	add	x3, x3, :lo12:.Lglue_.str.5
	mov	x0, x20
	ldr	x8, [x8, #904]
	mov	x1, x21
	blr	x8
	mov	x2, x0
	cbz	x2, .Lglue_BB4_10
.Lglue_BB4_9:
	ldr	x8, [x20]
	ldr	x3, [x24, :lo12:gCtx]
	mov	x0, x20
	mov	x1, x21
	mov	x4, x19
	ldr	x8, [x8, #1128]
	blr	x8
.Lglue_BB4_10:
	ldr	x8, [x20]
	mov	x0, x20
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB4_12
// %bb.11:
	ldr	x8, [x20]
	mov	x0, x20
	ldr	x8, [x8, #136]
	blr	x8
.Lglue_BB4_12:
	cbz	x21, .Lglue_BB4_14
// %bb.13:
	ldr	x8, [x20]
	mov	x0, x20
	mov	x1, x21
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB4_14:
	ldr	x0, [x22, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w23, eq
	cmp	w8, #1
	b.ne	.Lglue_BB4_16
// %bb.15:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB4_16:
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #64                  // 8-byte Folded Reload
	ret
.Lglue_BB4_17:
	mov	x2, xzr
	cbnz	x2, .Lglue_BB4_9
	b	.Lglue_BB4_10
.Lglue_func_end4:
	.size	xt_android_unbind, .Lglue_func_end4-xt_android_unbind
                                        // -- End function
	.globl	xt_android_my_uid               // -- Begin function xt_android_my_uid
	.p2align	2
	.type	xt_android_my_uid,@function
xt_android_my_uid:                      // @xt_android_my_uid
// %bb.0:
	sub	sp, sp, #64
	stp	x22, x21, [sp, #32]             // 16-byte Folded Spill
	adrp	x22, gVm
	ldr	x0, [x22, :lo12:gVm]
	stp	x30, x23, [sp, #16]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #48]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB5_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w23, ne
	cbz	w0, .Lglue_BB5_7
// %bb.2:
	ldr	x0, [x22, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB5_7
.Lglue_BB5_3:
	mov	w23, wzr
	mov	x19, xzr
	cbz	x19, .Lglue_BB5_8
.Lglue_BB5_4:
	mov	x0, x19
	bl	xt_helper
	mov	x20, x0
	cbz	x0, .Lglue_BB5_9
// %bb.5:
	ldr	x8, [x19]
	adrp	x2, .Lglue_.str.6
	add	x2, x2, :lo12:.Lglue_.str.6
	adrp	x3, .Lglue_.str.7
	add	x3, x3, :lo12:.Lglue_.str.7
	mov	x0, x19
	ldr	x8, [x8, #904]
	mov	x1, x20
	blr	x8
	mov	x2, x0
	cbz	x2, .Lglue_BB5_10
.Lglue_BB5_6:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #1032]
	blr	x8
	mov	w21, w0
	b	.Lglue_BB5_11
.Lglue_BB5_7:
	ldr	x19, [sp, #8]
	cbnz	x19, .Lglue_BB5_4
.Lglue_BB5_8:
	mov	w21, #-1                        // =0xffffffff
	b	.Lglue_BB5_17
.Lglue_BB5_9:
	mov	x2, xzr
	cbnz	x2, .Lglue_BB5_6
.Lglue_BB5_10:
	mov	w21, #-1                        // =0xffffffff
.Lglue_BB5_11:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB5_13
// %bb.12:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #136]
	blr	x8
	mov	w21, #-1                        // =0xffffffff
.Lglue_BB5_13:
	cbz	x20, .Lglue_BB5_15
// %bb.14:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB5_15:
	ldr	x0, [x22, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w23, eq
	cmp	w8, #1
	b.ne	.Lglue_BB5_17
// %bb.16:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB5_17:
	mov	w0, w21
	ldp	x20, x19, [sp, #48]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x23, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #64
	ret
.Lglue_func_end5:
	.size	xt_android_my_uid, .Lglue_func_end5-xt_android_my_uid
                                        // -- End function
	.globl	xt_android_uid_for_package      // -- Begin function xt_android_uid_for_package
	.p2align	2
	.type	xt_android_uid_for_package,@function
xt_android_uid_for_package:             // @xt_android_uid_for_package
// %bb.0:
	str	x30, [sp, #-80]!                // 8-byte Folded Spill
	stp	x24, x23, [sp, #32]             // 16-byte Folded Spill
	adrp	x24, gVm
	stp	x22, x21, [sp, #48]             // 16-byte Folded Spill
	mov	x21, x0
	ldr	x0, [x24, :lo12:gVm]
	stp	x26, x25, [sp, #16]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB6_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w25, ne
	cbz	w0, .Lglue_BB6_4
// %bb.2:
	ldr	x0, [x24, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB6_4
.Lglue_BB6_3:
	mov	w25, wzr
	mov	x19, xzr
	cbnz	x21, .Lglue_BB6_5
	b	.Lglue_BB6_10
.Lglue_BB6_4:
	ldr	x19, [sp, #8]
	cbz	x21, .Lglue_BB6_10
.Lglue_BB6_5:
	cbz	x19, .Lglue_BB6_10
// %bb.6:
	adrp	x26, gCtx
	ldr	x8, [x26, :lo12:gCtx]
	cbz	x8, .Lglue_BB6_10
// %bb.7:
	mov	x0, x19
	bl	xt_helper
	mov	x20, x0
	cbz	x0, .Lglue_BB6_11
// %bb.8:
	ldr	x8, [x19]
	adrp	x2, .Lglue_.str.8
	add	x2, x2, :lo12:.Lglue_.str.8
	adrp	x3, .Lglue_.str.9
	add	x3, x3, :lo12:.Lglue_.str.9
	mov	x0, x19
	ldr	x8, [x8, #904]
	mov	x1, x20
	blr	x8
	mov	x23, x0
	cbz	x23, .Lglue_BB6_12
.Lglue_BB6_9:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x21
	ldr	x8, [x8, #1336]
	blr	x8
	mov	x22, x0
	mov	w21, #-1                        // =0xffffffff
	cbnz	x23, .Lglue_BB6_13
	b	.Lglue_BB6_15
.Lglue_BB6_10:
	ldr	x0, [x24, :lo12:gVm]
	mov	w21, #-1                        // =0xffffffff
	cmp	x0, #0
	csel	w8, wzr, w25, eq
	tbnz	w8, #0, .Lglue_BB6_22
	b	.Lglue_BB6_23
.Lglue_BB6_11:
	mov	x23, xzr
	cbnz	x23, .Lglue_BB6_9
.Lglue_BB6_12:
	mov	x22, xzr
	mov	w21, #-1                        // =0xffffffff
	cbz	x23, .Lglue_BB6_15
.Lglue_BB6_13:
	cbz	x22, .Lglue_BB6_15
// %bb.14:
	ldr	x8, [x19]
	ldr	x3, [x26, :lo12:gCtx]
	mov	x0, x19
	mov	x1, x20
	mov	x2, x23
	mov	x4, x22
	ldr	x8, [x8, #1032]
	blr	x8
	mov	w21, w0
.Lglue_BB6_15:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB6_17
// %bb.16:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #136]
	blr	x8
	mov	w21, #-1                        // =0xffffffff
.Lglue_BB6_17:
	cbz	x22, .Lglue_BB6_19
// %bb.18:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB6_19:
	cbz	x20, .Lglue_BB6_21
// %bb.20:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB6_21:
	ldr	x0, [x24, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w25, eq
	cmp	w8, #1
	b.ne	.Lglue_BB6_23
.Lglue_BB6_22:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB6_23:
	mov	w0, w21
	ldp	x20, x19, [sp, #64]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #80                  // 8-byte Folded Reload
	ret
.Lglue_func_end6:
	.size	xt_android_uid_for_package, .Lglue_func_end6-xt_android_uid_for_package
                                        // -- End function
	.globl	xt_android_same_signature       // -- Begin function xt_android_same_signature
	.p2align	2
	.type	xt_android_same_signature,@function
xt_android_same_signature:              // @xt_android_same_signature
// %bb.0:
	sub	sp, sp, #80
	stp	x24, x23, [sp, #32]             // 16-byte Folded Spill
	adrp	x23, gVm
	stp	x20, x19, [sp, #64]             // 16-byte Folded Spill
	mov	w20, w0
	ldr	x0, [x23, :lo12:gVm]
	mov	w19, w1
	stp	x30, x25, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB7_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w24, ne
	cbz	w0, .Lglue_BB7_4
// %bb.2:
	ldr	x0, [x23, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB7_4
.Lglue_BB7_3:
	mov	w24, wzr
	mov	x21, xzr
	cbnz	x21, .Lglue_BB7_5
	b	.Lglue_BB7_9
.Lglue_BB7_4:
	ldr	x21, [sp, #8]
	cbz	x21, .Lglue_BB7_9
.Lglue_BB7_5:
	adrp	x25, gCtx
	ldr	x8, [x25, :lo12:gCtx]
	cbz	x8, .Lglue_BB7_9
// %bb.6:
	mov	x0, x21
	bl	xt_helper
	mov	x22, x0
	cbz	x0, .Lglue_BB7_12
// %bb.7:
	ldr	x8, [x21]
	adrp	x2, .Lglue_.str.10
	add	x2, x2, :lo12:.Lglue_.str.10
	adrp	x3, .Lglue_.str.11
	add	x3, x3, :lo12:.Lglue_.str.11
	mov	x0, x21
	ldr	x8, [x8, #904]
	mov	x1, x22
	blr	x8
	mov	x2, x0
	cbz	x2, .Lglue_BB7_13
.Lglue_BB7_8:
	ldr	x8, [x21]
	ldr	x3, [x25, :lo12:gCtx]
	mov	x0, x21
	mov	x1, x22
	mov	w4, w20
	mov	w5, w19
	ldr	x8, [x8, #936]
	blr	x8
	mov	w19, w0
	b	.Lglue_BB7_14
.Lglue_BB7_9:
	ldr	x0, [x23, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w24, eq
	cmp	w8, #1
	b.ne	.Lglue_BB7_11
// %bb.10:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB7_11:
	mov	w0, wzr
	b	.Lglue_BB7_21
.Lglue_BB7_12:
	mov	x2, xzr
	cbnz	x2, .Lglue_BB7_8
.Lglue_BB7_13:
	mov	w19, wzr
.Lglue_BB7_14:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB7_16
// %bb.15:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #136]
	blr	x8
	mov	w19, wzr
.Lglue_BB7_16:
	cbz	x22, .Lglue_BB7_18
// %bb.17:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB7_18:
	ldr	x0, [x23, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w24, eq
	cmp	w8, #1
	b.ne	.Lglue_BB7_20
// %bb.19:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB7_20:
	and	w8, w19, #0xff
	cmp	w8, #1
	cset	w0, eq
.Lglue_BB7_21:
	ldp	x20, x19, [sp, #64]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x25, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lglue_func_end7:
	.size	xt_android_same_signature, .Lglue_func_end7-xt_android_same_signature
                                        // -- End function
	.globl	xt_android_cert_uid             // -- Begin function xt_android_cert_uid
	.p2align	2
	.type	xt_android_cert_uid,@function
xt_android_cert_uid:                    // @xt_android_cert_uid
// %bb.0:
	sub	sp, sp, #96
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	adrp	x26, gVm
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	mov	w23, w0
	ldr	x0, [x26, :lo12:gVm]
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	mov	w20, w2
	mov	x19, x1
	stp	x30, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB8_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w27, ne
	cbz	w0, .Lglue_BB8_4
// %bb.2:
	ldr	x0, [x26, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB8_4
.Lglue_BB8_3:
	mov	w27, wzr
	mov	x21, xzr
	cmp	w20, #1
	b.ge	.Lglue_BB8_5
	b	.Lglue_BB8_11
.Lglue_BB8_4:
	ldr	x21, [sp, #8]
	cmp	w20, #1
	b.lt	.Lglue_BB8_11
.Lglue_BB8_5:
	cbz	x19, .Lglue_BB8_11
// %bb.6:
	cbz	x21, .Lglue_BB8_11
// %bb.7:
	adrp	x24, gCtx
	ldr	x8, [x24, :lo12:gCtx]
	cbz	x8, .Lglue_BB8_11
// %bb.8:
	mov	x0, x21
	bl	xt_helper
	mov	x22, x0
	cbz	x0, .Lglue_BB8_12
// %bb.9:
	ldr	x8, [x21]
	adrp	x2, .Lglue_.str.12
	add	x2, x2, :lo12:.Lglue_.str.12
	adrp	x3, .Lglue_.str.13
	add	x3, x3, :lo12:.Lglue_.str.13
	mov	x0, x21
	ldr	x8, [x8, #904]
	mov	x1, x22
	blr	x8
	mov	x2, x0
	cbz	x2, .Lglue_BB8_13
.Lglue_BB8_10:
	ldr	x8, [x21]
	ldr	x3, [x24, :lo12:gCtx]
	mov	x0, x21
	mov	x1, x22
	mov	w4, w23
	ldr	x8, [x8, #912]
	blr	x8
	mov	x23, x0
	b	.Lglue_BB8_14
.Lglue_BB8_11:
	ldr	x0, [x26, :lo12:gVm]
	mov	w24, #-1                        // =0xffffffff
	cmp	x0, #0
	csel	w8, wzr, w27, eq
	tbnz	w8, #0, .Lglue_BB8_23
	b	.Lglue_BB8_24
.Lglue_BB8_12:
	mov	x2, xzr
	cbnz	x2, .Lglue_BB8_10
.Lglue_BB8_13:
	mov	x23, xzr
.Lglue_BB8_14:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB8_16
// %bb.15:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #136]
	blr	x8
	mov	x23, xzr
.Lglue_BB8_16:
	cbz	x23, .Lglue_BB8_25
// %bb.17:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x23
	ldr	x8, [x8, #1368]
	blr	x8
	ldr	x8, [x21]
	cmp	w0, #1
	mov	w24, #-1                        // =0xffffffff
	b.lt	.Lglue_BB8_20
// %bb.18:
	mov	w25, w0
	cmp	w0, w20
	b.gt	.Lglue_BB8_20
// %bb.19:
	ldr	x8, [x8, #1600]
	mov	x0, x21
	mov	x1, x23
	mov	w2, wzr
	mov	w3, w25
	mov	x4, x19
	blr	x8
	ldr	x8, [x21]
	mov	w24, w25
.Lglue_BB8_20:
	ldr	x8, [x8, #184]
	mov	x0, x21
	mov	x1, x23
	blr	x8
	cbz	x22, .Lglue_BB8_22
.Lglue_BB8_21:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB8_22:
	ldr	x0, [x26, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w27, eq
	cmp	w8, #1
	b.ne	.Lglue_BB8_24
.Lglue_BB8_23:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB8_24:
	mov	w0, w24
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x30, x27, [sp, #16]             // 16-byte Folded Reload
	add	sp, sp, #96
	ret
.Lglue_BB8_25:
	mov	w24, #-1                        // =0xffffffff
	cbnz	x22, .Lglue_BB8_21
	b	.Lglue_BB8_22
.Lglue_func_end8:
	.size	xt_android_cert_uid, .Lglue_func_end8-xt_android_cert_uid
                                        // -- End function
	.globl	xt_android_cert_package         // -- Begin function xt_android_cert_package
	.p2align	2
	.type	xt_android_cert_package,@function
xt_android_cert_package:                // @xt_android_cert_package
// %bb.0:
	str	x30, [sp, #-96]!                // 8-byte Folded Spill
	stp	x26, x25, [sp, #32]             // 16-byte Folded Spill
	adrp	x26, gVm
	stp	x24, x23, [sp, #48]             // 16-byte Folded Spill
	mov	x23, x0
	ldr	x0, [x26, :lo12:gVm]
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	mov	w20, w2
	mov	x19, x1
	stp	x28, x27, [sp, #16]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #64]             // 16-byte Folded Spill
	str	xzr, [sp, #8]
	cbz	x0, .Lglue_BB9_3
// %bb.1:
	ldr	x8, [x0]
	mov	w2, #6                          // =0x6
	add	x1, sp, #8
	movk	w2, #1, lsl #16
	ldr	x8, [x8, #48]
	blr	x8
	cmp	w0, #0
	cset	w27, ne
	cbz	w0, .Lglue_BB9_4
// %bb.2:
	ldr	x0, [x26, :lo12:gVm]
	add	x1, sp, #8
	mov	x2, xzr
	ldr	x8, [x0]
	ldr	x8, [x8, #32]
	blr	x8
	cbz	w0, .Lglue_BB9_4
.Lglue_BB9_3:
	mov	w27, wzr
	mov	x21, xzr
	cmp	w20, #1
	b.ge	.Lglue_BB9_5
	b	.Lglue_BB9_12
.Lglue_BB9_4:
	ldr	x21, [sp, #8]
	cmp	w20, #1
	b.lt	.Lglue_BB9_12
.Lglue_BB9_5:
	cbz	x19, .Lglue_BB9_12
// %bb.6:
	cbz	x23, .Lglue_BB9_12
// %bb.7:
	cbz	x21, .Lglue_BB9_12
// %bb.8:
	adrp	x28, gCtx
	ldr	x8, [x28, :lo12:gCtx]
	cbz	x8, .Lglue_BB9_12
// %bb.9:
	mov	x0, x21
	bl	xt_helper
	mov	x22, x0
	cbz	x0, .Lglue_BB9_13
// %bb.10:
	ldr	x8, [x21]
	adrp	x2, .Lglue_.str.14
	add	x2, x2, :lo12:.Lglue_.str.14
	adrp	x3, .Lglue_.str.15
	add	x3, x3, :lo12:.Lglue_.str.15
	mov	x0, x21
	ldr	x8, [x8, #904]
	mov	x1, x22
	blr	x8
	mov	x25, x0
	cbz	x25, .Lglue_BB9_14
.Lglue_BB9_11:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x23
	ldr	x8, [x8, #1336]
	blr	x8
	mov	x24, x0
	mov	x23, xzr
	cbnz	x25, .Lglue_BB9_15
	b	.Lglue_BB9_17
.Lglue_BB9_12:
	ldr	x0, [x26, :lo12:gVm]
	mov	w24, #-1                        // =0xffffffff
	cmp	x0, #0
	csel	w8, wzr, w27, eq
	tbnz	w8, #0, .Lglue_BB9_28
	b	.Lglue_BB9_29
.Lglue_BB9_13:
	mov	x25, xzr
	cbnz	x25, .Lglue_BB9_11
.Lglue_BB9_14:
	mov	x24, xzr
	mov	x23, xzr
	cbz	x25, .Lglue_BB9_17
.Lglue_BB9_15:
	cbz	x24, .Lglue_BB9_17
// %bb.16:
	ldr	x8, [x21]
	ldr	x3, [x28, :lo12:gCtx]
	mov	x0, x21
	mov	x1, x22
	mov	x2, x25
	mov	x4, x24
	ldr	x8, [x8, #912]
	blr	x8
	mov	x23, x0
.Lglue_BB9_17:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #1824]
	blr	x8
	tst	w0, #0xff
	b.eq	.Lglue_BB9_19
// %bb.18:
	ldr	x8, [x21]
	mov	x0, x21
	ldr	x8, [x8, #136]
	blr	x8
	mov	x23, xzr
.Lglue_BB9_19:
	cbz	x24, .Lglue_BB9_21
// %bb.20:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x24
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB9_21:
	cbz	x23, .Lglue_BB9_30
// %bb.22:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x23
	ldr	x8, [x8, #1368]
	blr	x8
	ldr	x8, [x21]
	cmp	w0, #1
	mov	w24, #-1                        // =0xffffffff
	b.lt	.Lglue_BB9_25
// %bb.23:
	mov	w25, w0
	cmp	w0, w20
	b.gt	.Lglue_BB9_25
// %bb.24:
	ldr	x8, [x8, #1600]
	mov	x0, x21
	mov	x1, x23
	mov	w2, wzr
	mov	w3, w25
	mov	x4, x19
	blr	x8
	ldr	x8, [x21]
	mov	w24, w25
.Lglue_BB9_25:
	ldr	x8, [x8, #184]
	mov	x0, x21
	mov	x1, x23
	blr	x8
	cbz	x22, .Lglue_BB9_27
.Lglue_BB9_26:
	ldr	x8, [x21]
	mov	x0, x21
	mov	x1, x22
	ldr	x8, [x8, #184]
	blr	x8
.Lglue_BB9_27:
	ldr	x0, [x26, :lo12:gVm]
	cmp	x0, #0
	csel	w8, wzr, w27, eq
	cmp	w8, #1
	b.ne	.Lglue_BB9_29
.Lglue_BB9_28:
	ldr	x8, [x0]
	ldr	x8, [x8, #40]
	blr	x8
.Lglue_BB9_29:
	mov	w0, w24
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #64]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #48]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #32]             // 16-byte Folded Reload
	ldp	x28, x27, [sp, #16]             // 16-byte Folded Reload
	ldr	x30, [sp], #96                  // 8-byte Folded Reload
	ret
.Lglue_BB9_30:
	mov	w24, #-1                        // =0xffffffff
	cbnz	x22, .Lglue_BB9_26
	b	.Lglue_BB9_27
.Lglue_func_end9:
	.size	xt_android_cert_package, .Lglue_func_end9-xt_android_cert_package
                                        // -- End function
	.globl	Java_org_compile_1xc_XcIPC_nativeConnected // -- Begin function Java_org_compile_1xc_XcIPC_nativeConnected
	.p2align	2
	.type	Java_org_compile_1xc_XcIPC_nativeConnected,@function
Java_org_compile_1xc_XcIPC_nativeConnected: // @Java_org_compile_1xc_XcIPC_nativeConnected
// %bb.0:
	adrp	x8, xt_android_hook_connected
	ldr	x9, [x8, :lo12:xt_android_hook_connected]
	cbz	x9, .Lglue_BB10_2
// %bb.1:
	ldr	x4, [x8, :lo12:xt_android_hook_connected]
	mov	w1, w2
	mov	x2, x3
	br	x4
.Lglue_BB10_2:
	ret
.Lglue_func_end10:
	.size	Java_org_compile_1xc_XcIPC_nativeConnected, .Lglue_func_end10-Java_org_compile_1xc_XcIPC_nativeConnected
                                        // -- End function
	.globl	Java_org_compile_1xc_XcIPC_nativeDisconnected // -- Begin function Java_org_compile_1xc_XcIPC_nativeDisconnected
	.p2align	2
	.type	Java_org_compile_1xc_XcIPC_nativeDisconnected,@function
Java_org_compile_1xc_XcIPC_nativeDisconnected: // @Java_org_compile_1xc_XcIPC_nativeDisconnected
// %bb.0:
	adrp	x8, xt_android_hook_disconnected
	ldr	x9, [x8, :lo12:xt_android_hook_disconnected]
	cbz	x9, .Lglue_BB11_2
// %bb.1:
	ldr	x1, [x8, :lo12:xt_android_hook_disconnected]
	mov	w0, w2
	br	x1
.Lglue_BB11_2:
	ret
.Lglue_func_end11:
	.size	Java_org_compile_1xc_XcIPC_nativeDisconnected, .Lglue_func_end11-Java_org_compile_1xc_XcIPC_nativeDisconnected
                                        // -- End function
	.globl	Java_org_compile_1xc_XcIPCService_nativeStart // -- Begin function Java_org_compile_1xc_XcIPCService_nativeStart
	.p2align	2
	.type	Java_org_compile_1xc_XcIPCService_nativeStart,@function
Java_org_compile_1xc_XcIPCService_nativeStart: // @Java_org_compile_1xc_XcIPCService_nativeStart
// %bb.0:
	sub	sp, sp, #96
	ldr	x8, [x0]
	adrp	x1, gVm
	add	x1, x1, :lo12:gVm
	stp	x30, x21, [sp, #64]             // 16-byte Folded Spill
	ldr	x8, [x8, #1752]
	stp	x20, x19, [sp, #80]             // 16-byte Folded Spill
	mov	x19, x0
	mov	x20, x2
	blr	x8
	adrp	x21, gCtx
	ldr	x1, [x21, :lo12:gCtx]
	cbz	x1, .Lglue_BB12_2
// %bb.1:
	ldr	x8, [x19]
	mov	x0, x19
	ldr	x8, [x8, #176]
	blr	x8
.Lglue_BB12_2:
	ldr	x8, [x19]
	mov	x0, x19
	mov	x1, x20
	ldr	x8, [x8, #168]
	blr	x8
	str	x0, [x21, :lo12:gCtx]
	add	x0, sp, #8
	bl	pthread_attr_init
	add	x0, sp, #8
	mov	w1, #1                          // =0x1
	bl	pthread_attr_setdetachstate
	adrp	x2, xt_service_main
	add	x2, x2, :lo12:xt_service_main
	mov	x0, sp
	add	x1, sp, #8
	mov	x3, xzr
	bl	pthread_create
	add	x0, sp, #8
	bl	pthread_attr_destroy
	ldp	x20, x19, [sp, #80]             // 16-byte Folded Reload
	ldp	x30, x21, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #96
	ret
.Lglue_func_end12:
	.size	Java_org_compile_1xc_XcIPCService_nativeStart, .Lglue_func_end12-Java_org_compile_1xc_XcIPCService_nativeStart
                                        // -- End function
	.p2align	2                               // -- Begin function xt_service_main
	.type	xt_service_main,@function
xt_service_main:                        // @xt_service_main
// %bb.0:
	sub	sp, sp, #32
	adrp	x0, .Lglue_.str.21
	add	x0, x0, :lo12:.Lglue_.str.21
	adrp	x1, .Lglue_.str.22
	add	x1, x1, :lo12:.Lglue_.str.22
	mov	w2, #1                          // =0x1
	stp	x30, x19, [sp, #16]             // 16-byte Folded Spill
	bl	setenv
	add	x0, sp, #8
	bl	pipe
	cbnz	w0, .Lglue_BB13_2
// %bb.1:
	ldr	w0, [sp, #12]
	mov	w1, #1                          // =0x1
	bl	dup2
	ldr	w0, [sp, #12]
	mov	w1, #2                          // =0x2
	bl	dup2
	adrp	x8, :got:stdout
	mov	x1, xzr
	mov	w2, #1                          // =0x1
	ldr	x8, [x8, :got_lo12:stdout]
	mov	x3, xzr
	ldr	x0, [x8]
	bl	setvbuf
	adrp	x8, :got:stderr
	mov	x1, xzr
	mov	w2, #2                          // =0x2
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x3, xzr
	ldr	x0, [x8]
	bl	setvbuf
	ldrsw	x3, [sp, #8]
	adrp	x2, xt_log_pump
	add	x2, x2, :lo12:xt_log_pump
	mov	x0, sp
	mov	x1, xzr
	bl	pthread_create
.Lglue_BB13_2:
	adrp	x19, .Lglue_.str.23
	add	x19, x19, :lo12:.Lglue_.str.23
	adrp	x2, .Lglue_.str.24
	add	x2, x2, :lo12:.Lglue_.str.24
	mov	w0, #4                          // =0x4
	mov	x1, x19
	bl	__android_log_write
	bl	xt_main
	mov	x0, xzr
	bl	fflush
	mov	w0, #3392                       // =0xd40
	movk	w0, #3, lsl #16
	bl	usleep
	adrp	x2, .Lglue_.str.25
	add	x2, x2, :lo12:.Lglue_.str.25
	mov	w0, #4                          // =0x4
	mov	x1, x19
	bl	__android_log_write
	ldp	x30, x19, [sp, #16]             // 16-byte Folded Reload
	mov	x0, xzr
	add	sp, sp, #32
	ret
.Lglue_func_end13:
	.size	xt_service_main, .Lglue_func_end13-xt_service_main
                                        // -- End function
	.globl	Java_org_compile_1xc_XcIPCService_nativeBind // -- Begin function Java_org_compile_1xc_XcIPCService_nativeBind
	.p2align	2
	.type	Java_org_compile_1xc_XcIPCService_nativeBind,@function
Java_org_compile_1xc_XcIPCService_nativeBind: // @Java_org_compile_1xc_XcIPCService_nativeBind
// %bb.0:
	cbz	x2, .Lglue_BB14_7
// %bb.1:
	stp	x30, x23, [sp, #-48]!           // 16-byte Folded Spill
	ldr	x8, [x0]
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	mov	x19, x2
	mov	x1, x2
	mov	x2, xzr
	stp	x22, x21, [sp, #16]             // 16-byte Folded Spill
	ldr	x8, [x8, #1352]
	mov	x20, x0
	blr	x8
	cbz	x0, .Lglue_BB14_10
// %bb.2:
	mov	x21, x0
	mov	w23, #2000                      // =0x7d0
	adrp	x22, xt_android_hook_bind
.Lglue_BB14_3:                               // =>This Inner Loop Header: Depth=1
	ldr	x8, [x22, :lo12:xt_android_hook_bind]
	cbnz	x8, .Lglue_BB14_5
// %bb.4:                               //   in Loop: Header=BB14_3 Depth=1
	mov	w0, #5000                       // =0x1388
	bl	usleep
	subs	w23, w23, #1
	b.ne	.Lglue_BB14_3
.Lglue_BB14_5:
	ldr	x8, [x22, :lo12:xt_android_hook_bind]
	cbz	x8, .Lglue_BB14_8
// %bb.6:
	ldr	x8, [x22, :lo12:xt_android_hook_bind]
	mov	x0, x20
	mov	x1, x21
	blr	x8
	mov	x22, x0
	b	.Lglue_BB14_9
.Lglue_BB14_7:
	mov	x0, xzr
	ret
.Lglue_BB14_8:
	mov	x22, xzr
.Lglue_BB14_9:
	ldr	x8, [x20]
	mov	x0, x20
	mov	x1, x19
	mov	x2, x21
	ldr	x8, [x8, #1360]
	blr	x8
	mov	x0, x22
.Lglue_BB14_10:
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #16]             // 16-byte Folded Reload
	ldp	x30, x23, [sp], #48             // 16-byte Folded Reload
	ret
.Lglue_func_end14:
	.size	Java_org_compile_1xc_XcIPCService_nativeBind, .Lglue_func_end14-Java_org_compile_1xc_XcIPCService_nativeBind
                                        // -- End function
	.globl	ANativeActivity_onCreate        // -- Begin function ANativeActivity_onCreate
	.p2align	2
	.type	ANativeActivity_onCreate,@function
ANativeActivity_onCreate:               // @ANativeActivity_onCreate
// %bb.0:
	sub	sp, sp, #80
	stp	x30, x19, [sp, #64]             // 16-byte Folded Spill
	mov	x19, x0
	adrp	x9, gVm
	ldp	x8, x0, [x0, #8]
	str	x8, [x9, :lo12:gVm]
	cbz	x0, .Lglue_BB15_3
// %bb.1:
	ldr	x1, [x19, #24]
	cbz	x1, .Lglue_BB15_3
// %bb.2:
	ldr	x8, [x0]
	ldr	x8, [x8, #168]
	blr	x8
	adrp	x8, gCtx
	str	x0, [x8, :lo12:gCtx]
.Lglue_BB15_3:
	add	x0, sp, #8
	bl	pthread_attr_init
	add	x0, sp, #8
	mov	w1, #1                          // =0x1
	bl	pthread_attr_setdetachstate
	adrp	x2, xt_activity_main
	add	x2, x2, :lo12:xt_activity_main
	mov	x0, sp
	add	x1, sp, #8
	mov	x3, x19
	bl	pthread_create
	add	x0, sp, #8
	bl	pthread_attr_destroy
	ldp	x30, x19, [sp, #64]             // 16-byte Folded Reload
	add	sp, sp, #80
	ret
.Lglue_func_end15:
	.size	ANativeActivity_onCreate, .Lglue_func_end15-ANativeActivity_onCreate
                                        // -- End function
	.p2align	2                               // -- Begin function xt_activity_main
	.type	xt_activity_main,@function
xt_activity_main:                       // @xt_activity_main
// %bb.0:
	sub	sp, sp, #48
	stp	x20, x19, [sp, #32]             // 16-byte Folded Spill
	mov	x19, x0
	add	x0, sp, #24
	str	x30, [sp, #16]                  // 8-byte Folded Spill
	bl	pipe
	cbnz	w0, .Lglue_BB16_2
// %bb.1:
	ldr	w0, [sp, #28]
	mov	w1, #1                          // =0x1
	bl	dup2
	ldr	w0, [sp, #28]
	mov	w1, #2                          // =0x2
	bl	dup2
	adrp	x8, :got:stdout
	mov	x1, xzr
	mov	w2, #1                          // =0x1
	ldr	x8, [x8, :got_lo12:stdout]
	mov	x3, xzr
	ldr	x0, [x8]
	bl	setvbuf
	adrp	x8, :got:stderr
	mov	x1, xzr
	mov	w2, #2                          // =0x2
	ldr	x8, [x8, :got_lo12:stderr]
	mov	x3, xzr
	ldr	x0, [x8]
	bl	setvbuf
	ldrsw	x3, [sp, #24]
	adrp	x2, xt_log_pump
	add	x2, x2, :lo12:xt_log_pump
	add	x0, sp, #8
	mov	x1, xzr
	bl	pthread_create
.Lglue_BB16_2:
	adrp	x20, .Lglue_.str.23
	add	x20, x20, :lo12:.Lglue_.str.23
	adrp	x2, .Lglue_.str.24
	add	x2, x2, :lo12:.Lglue_.str.24
	mov	w0, #4                          // =0x4
	mov	x1, x20
	bl	__android_log_write
	bl	xt_main
	mov	x0, xzr
	bl	fflush
	mov	w0, #3392                       // =0xd40
	movk	w0, #3, lsl #16
	bl	usleep
	adrp	x2, .Lglue_.str.25
	add	x2, x2, :lo12:.Lglue_.str.25
	mov	w0, #4                          // =0x4
	mov	x1, x20
	bl	__android_log_write
	mov	x0, x19
	bl	ANativeActivity_finish
	ldp	x20, x19, [sp, #32]             // 16-byte Folded Reload
	mov	x0, xzr
	ldr	x30, [sp, #16]                  // 8-byte Folded Reload
	add	sp, sp, #48
	ret
.Lglue_func_end16:
	.size	xt_activity_main, .Lglue_func_end16-xt_activity_main
                                        // -- End function
	.p2align	2                               // -- Begin function xt_log_pump
	.type	xt_log_pump,@function
xt_log_pump:                            // @xt_log_pump
// %bb.0:
	stp	x29, x30, [sp, #-80]!           // 16-byte Folded Spill
	stp	x26, x25, [sp, #16]             // 16-byte Folded Spill
	stp	x24, x23, [sp, #32]             // 16-byte Folded Spill
	stp	x22, x21, [sp, #48]             // 16-byte Folded Spill
	stp	x20, x19, [sp, #64]             // 16-byte Folded Spill
	sub	sp, sp, #1536
	add	x1, sp, #1024
	mov	w2, #512                        // =0x200
	mov	x19, x0
	add	x21, sp, #1024
	bl	read
	cmp	x0, #1
	b.lt	.Lglue_BB17_11
// %bb.1:
	mov	x23, xzr
	mov	x22, sp
	adrp	x20, .Lglue_.str.23
	add	x20, x20, :lo12:.Lglue_.str.23
	b	.Lglue_BB17_3
.Lglue_BB17_2:                               //   in Loop: Header=BB17_3 Depth=1
	add	x1, sp, #1024
	mov	w0, w19
	mov	w2, #512                        // =0x200
	bl	read
	cmp	x0, #1
	b.lt	.Lglue_BB17_12
.Lglue_BB17_3:                               // =>This Loop Header: Depth=1
                                        //     Child Loop BB17_6 Depth 2
	cmp	x0, #1
	mov	x24, xzr
	csinc	x25, x0, xzr, hi
	b	.Lglue_BB17_6
.Lglue_BB17_4:                               //   in Loop: Header=BB17_6 Depth=2
	add	x8, x23, #1
	strb	w26, [x22, x23]
	mov	x23, x8
.Lglue_BB17_5:                               //   in Loop: Header=BB17_6 Depth=2
	add	x24, x24, #1
	cmp	x25, x24
	b.eq	.Lglue_BB17_2
.Lglue_BB17_6:                               //   Parent Loop BB17_3 Depth=1
                                        // =>  This Inner Loop Header: Depth=2
	ldrb	w26, [x21, x24]
	cmp	w26, #10
	b.eq	.Lglue_BB17_8
// %bb.7:                               //   in Loop: Header=BB17_6 Depth=2
	cmp	x23, #1023
	b.ne	.Lglue_BB17_4
.Lglue_BB17_8:                               //   in Loop: Header=BB17_6 Depth=2
	mov	x2, sp
	mov	w0, #4                          // =0x4
	mov	x1, x20
	strb	wzr, [x22, x23]
	bl	__android_log_write
	cmp	w26, #10
	b.ne	.Lglue_BB17_10
// %bb.9:                               //   in Loop: Header=BB17_6 Depth=2
	mov	x23, xzr
	b	.Lglue_BB17_5
.Lglue_BB17_10:                              //   in Loop: Header=BB17_6 Depth=2
	strb	w26, [sp]
	mov	w23, #1                         // =0x1
	b	.Lglue_BB17_5
.Lglue_BB17_11:
	mov	x23, xzr
.Lglue_BB17_12:
	cbz	x23, .Lglue_BB17_14
// %bb.13:
	mov	x8, sp
	adrp	x1, .Lglue_.str.23
	add	x1, x1, :lo12:.Lglue_.str.23
	mov	x2, sp
	mov	w0, #4                          // =0x4
	strb	wzr, [x8, x23]
	bl	__android_log_write
.Lglue_BB17_14:
	mov	x0, xzr
	add	sp, sp, #1536
	ldp	x20, x19, [sp, #64]             // 16-byte Folded Reload
	ldp	x22, x21, [sp, #48]             // 16-byte Folded Reload
	ldp	x24, x23, [sp, #32]             // 16-byte Folded Reload
	ldp	x26, x25, [sp, #16]             // 16-byte Folded Reload
	ldp	x29, x30, [sp], #80             // 16-byte Folded Reload
	ret
.Lglue_func_end17:
	.size	xt_log_pump, .Lglue_func_end17-xt_log_pump
                                        // -- End function
	.type	.Lglue_.str,@object                  // @.str
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lglue_.str:
	.asciz	"makeConnection"
	.size	.Lglue_.str, 15

	.type	.Lglue_.str.1,@object                // @.str.1
.Lglue_.str.1:
	.asciz	"(I)Landroid/content/ServiceConnection;"
	.size	.Lglue_.str.1, 39

	.type	gCtx,@object                    // @gCtx
	.local	gCtx
	.comm	gCtx,8,8
	.type	.Lglue_.str.2,@object                // @.str.2
.Lglue_.str.2:
	.asciz	"bind"
	.size	.Lglue_.str.2, 5

	.type	.Lglue_.str.3,@object                // @.str.3
.Lglue_.str.3:
	.asciz	"(Landroid/content/Context;Landroid/content/ServiceConnection;Ljava/lang/String;)I"
	.size	.Lglue_.str.3, 82

	.type	.Lglue_.str.4,@object                // @.str.4
.Lglue_.str.4:
	.asciz	"unbind"
	.size	.Lglue_.str.4, 7

	.type	.Lglue_.str.5,@object                // @.str.5
.Lglue_.str.5:
	.asciz	"(Landroid/content/Context;Landroid/content/ServiceConnection;)V"
	.size	.Lglue_.str.5, 64

	.type	.Lglue_.str.6,@object                // @.str.6
.Lglue_.str.6:
	.asciz	"myUid"
	.size	.Lglue_.str.6, 6

	.type	.Lglue_.str.7,@object                // @.str.7
.Lglue_.str.7:
	.asciz	"()I"
	.size	.Lglue_.str.7, 4

	.type	.Lglue_.str.8,@object                // @.str.8
.Lglue_.str.8:
	.asciz	"uidForPackage"
	.size	.Lglue_.str.8, 14

	.type	.Lglue_.str.9,@object                // @.str.9
.Lglue_.str.9:
	.asciz	"(Landroid/content/Context;Ljava/lang/String;)I"
	.size	.Lglue_.str.9, 47

	.type	.Lglue_.str.10,@object               // @.str.10
.Lglue_.str.10:
	.asciz	"sameSignature"
	.size	.Lglue_.str.10, 14

	.type	.Lglue_.str.11,@object               // @.str.11
.Lglue_.str.11:
	.asciz	"(Landroid/content/Context;II)Z"
	.size	.Lglue_.str.11, 31

	.type	.Lglue_.str.12,@object               // @.str.12
.Lglue_.str.12:
	.asciz	"certForUid"
	.size	.Lglue_.str.12, 11

	.type	.Lglue_.str.13,@object               // @.str.13
.Lglue_.str.13:
	.asciz	"(Landroid/content/Context;I)[B"
	.size	.Lglue_.str.13, 31

	.type	.Lglue_.str.14,@object               // @.str.14
.Lglue_.str.14:
	.asciz	"certForPackage"
	.size	.Lglue_.str.14, 15

	.type	.Lglue_.str.15,@object               // @.str.15
.Lglue_.str.15:
	.asciz	"(Landroid/content/Context;Ljava/lang/String;)[B"
	.size	.Lglue_.str.15, 48

	.type	xt_android_hook_connected,@object // @xt_android_hook_connected
	.bss
	.globl	xt_android_hook_connected
	.p2align	3, 0x0
xt_android_hook_connected:
	.xword	0
	.size	xt_android_hook_connected, 8

	.type	xt_android_hook_disconnected,@object // @xt_android_hook_disconnected
	.globl	xt_android_hook_disconnected
	.p2align	3, 0x0
xt_android_hook_disconnected:
	.xword	0
	.size	xt_android_hook_disconnected, 8

	.type	gVm,@object                     // @gVm
	.local	gVm
	.comm	gVm,8,8
	.type	xt_android_hook_bind,@object    // @xt_android_hook_bind
	.globl	xt_android_hook_bind
	.p2align	3, 0x0
xt_android_hook_bind:
	.xword	0
	.size	xt_android_hook_bind, 8

	.type	.Lglue_.str.16,@object               // @.str.16
	.section	.rodata.str1.1,"aMS",@progbits,1
.Lglue_.str.16:
	.asciz	"getClassLoader"
	.size	.Lglue_.str.16, 15

	.type	.Lglue_.str.17,@object               // @.str.17
.Lglue_.str.17:
	.asciz	"()Ljava/lang/ClassLoader;"
	.size	.Lglue_.str.17, 26

	.type	.Lglue_.str.18,@object               // @.str.18
.Lglue_.str.18:
	.asciz	"loadClass"
	.size	.Lglue_.str.18, 10

	.type	.Lglue_.str.19,@object               // @.str.19
.Lglue_.str.19:
	.asciz	"(Ljava/lang/String;)Ljava/lang/Class;"
	.size	.Lglue_.str.19, 38

	.type	.Lglue_.str.20,@object               // @.str.20
.Lglue_.str.20:
	.asciz	"org.compile_xc.XcIPC"
	.size	.Lglue_.str.20, 21

	.type	.Lglue_.str.21,@object               // @.str.21
.Lglue_.str.21:
	.asciz	"XC_IPC_SERVICE"
	.size	.Lglue_.str.21, 15

	.type	.Lglue_.str.22,@object               // @.str.22
.Lglue_.str.22:
	.asciz	"1"
	.size	.Lglue_.str.22, 2

	.type	.Lglue_.str.23,@object               // @.str.23
.Lglue_.str.23:
	.asciz	"xcapp"
	.size	.Lglue_.str.23, 6

	.type	.Lglue_.str.24,@object               // @.str.24
.Lglue_.str.24:
	.asciz	"=== xc start ==="
	.size	.Lglue_.str.24, 17

	.type	.Lglue_.str.25,@object               // @.str.25
.Lglue_.str.25:
	.asciz	"=== xc finished ==="
	.size	.Lglue_.str.25, 20

	.ident	"Android (12027248, +pgo, -bolt, +lto, -mlgo, based on r522817) clang version 18.0.1 (https://android.googlesource.com/toolchain/llvm-project d8003a456d14a3deb8054cdaa529ffbf02d9b262)"
	.section	".note.GNU-stack","",@progbits
