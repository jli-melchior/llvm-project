; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-exact-region-no-entry-hazards < %s | FileCheck -check-prefix=TRUST %s

; Hazards inside an exact region are the author's: the WMMA -> VALU hazard in
; the loop gets no v_nop. Hazards that straddle the boundary are resolved
; outside: before begin (s_wait_alu on every ALU dependency counter plus the
; padding the first region instructions need, looking ahead into the region),
; and after end (the normal recognizer looks back into the region).

; CHECK-LABEL: haz:
; CHECK:       v_wmma_f32_16x16x32_bf16 v[0:7], v[8:15], v[16:23], 0
; CHECK-NEXT:  s_wait_alu depctr_sa_sdst(0) depctr_va_vdst(0) depctr_va_sdst(0) depctr_va_ssrc(0) depctr_va_vcc(0) depctr_vm_vsrc(0)
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  ; exact region begin
; CHECK-NEXT: .LBB0_1:
; CHECK-NEXT:  ; =>This Inner Loop Header
; CHECK-NEXT:  v_add_f32_e64 v0, v0, v0
; CHECK-COUNT-8: v_mov_b64_e32
; CHECK-NEXT:  v_wmma_f32_16x16x32_bf16 v[0:7], v[8:15], v[16:23], v[0:7]
; CHECK-NEXT:  s_add_co_i32
; CHECK-NEXT:  s_cmp_lt_i32
; CHECK-NEXT:  s_cbranch_scc1 .LBB0_1
; CHECK-NEXT: ; %bb.2:
; CHECK-NEXT:  ; exact region end
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_nop
; CHECK-NEXT:  v_dual_mul_f32

; TRUST-LABEL: haz:
; TRUST:       v_wmma_f32_16x16x32_bf16 v[0:7], v[8:15], v[16:23], 0
; TRUST-NEXT:  ; exact region begin
; TRUST-NEXT: .LBB0_1:
define amdgpu_kernel void @haz(ptr addrspace(1) %out, <16 x bfloat> %A, <16 x bfloat> %B, i32 %n) {
entry:
  %c0 = call <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat> %A, <16 x bfloat> %B, i16 0, <8 x float> zeroinitializer, i1 false, i1 false)
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  %acc = phi <8 x float> [ %c0, %entry ], [ %acc2, %loop ]
  %e = extractelement <8 x float> %acc, i32 0
  %e2 = fmul float %e, 2.0
  %acc1 = insertelement <8 x float> %acc, float %e2, i32 0
  %acc2 = call <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat> %A, <16 x bfloat> %B, i16 0, <8 x float> %acc1, i1 false, i1 false)
  %i.n = add i32 %i, 1
  %cc = icmp slt i32 %i.n, %n
  br i1 %cc, label %loop, label %exit
exit:
  call void @llvm.amdgcn.exact.region.end()
  %f = extractelement <8 x float> %acc2, i32 0
  %f2 = fmul float %f, 3.0
  store float %f2, ptr addrspace(1) %out
  ret void
}
declare <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat>, <16 x bfloat>, i16, <8 x float>, i1, i1)
declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()
