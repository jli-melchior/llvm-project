; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-exact-region-flush=1023 < %s | FileCheck -check-prefix=FLUSHALL %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-exact-region-flush=0 -amdgpu-exact-region-no-entry-hazards < %s | FileCheck -check-prefix=TRUST %s

; llvm.amdgcn.exact.region.begin/end around a loop (begin in the preheader, end
; in the exit block). Inside the region the backend inserts no waits,
; s_delay_alu, s_clause, hazard padding or VOPD, and keeps the IR order. The
; marker's flags (509 = 0x1fd: flush everything except dscnt and tensorcnt)
; choose which counters are waited for before the region; dscnt and tensorcnt
; are inherited by the author's own waits. After the end marker the compiler
; is back in charge and waits for what the region left outstanding.

; CHECK-LABEL: region_loop:
; CHECK:       s_load_b256
; The block-exit glue of the preheader (PHI copies) is placed before begin.
; CHECK:       ds_load_b128 v[0:3]
; CHECK-NEXT:  ds_load_b128 v[4:7]
; CHECK-NEXT:  s_wait_kmcnt 0x0
; CHECK-NEXT:  v_mov_b64_e32 v[8:9], s[8:9]
; CHECK-NEXT:  v_mov_b64_e32 v[10:11], s[10:11]
; CHECK-NEXT:  v_mov_b64_e32 v[12:13], s[12:13]
; CHECK-NEXT:  v_mov_b64_e32 v[14:15], s[14:15]
; dscnt is inherited: no s_wait_dscnt for the two ds_loads before the region.
; CHECK-NEXT:  s_wait_alu depctr_sa_sdst(0) depctr_va_vdst(0) depctr_va_sdst(0) depctr_va_ssrc(0) depctr_va_vcc(0) depctr_vm_vsrc(0)
; CHECK-NEXT:  ; exact region begin (flags 509)
; CHECK-NEXT: .LBB0_1:
; CHECK-NEXT:  ; =>This Inner Loop Header
; CHECK-NEXT:  s_lshl_b32 s3, s2, 5
; CHECK-NEXT:  s_add_co_i32 s3, s6, s3
; CHECK-NEXT:  v_mov_b32_e32 v24, s3
; CHECK-NEXT:  ds_load_b128 v[16:19], v24
; CHECK-NEXT:  ds_load_b128 v[20:23], v24 offset:16
; CHECK-NEXT:  s_wait_dscnt 0x0
; CHECK-NEXT:  v_wmma_f32_16x16x32_bf16 v[8:15], v[0:7], v[16:23], v[8:15]
; CHECK-NEXT:  ds_load_b128 v[0:3], v24 offset:32
; CHECK-NEXT:  ds_load_b128 v[4:7], v24 offset:48
; CHECK-NEXT:  s_add_co_i32 s2, s2, 1
; CHECK-NEXT:  s_cmp_lt_i32 s2, s7
; CHECK-NEXT:  s_cbranch_scc1 .LBB0_1
; CHECK-NEXT: ; %bb.2:
; CHECK-NEXT:  ; exact region end
; The loads the region left in flight are waited for after the end marker.
; CHECK-NEXT:  s_wait_dscnt 0x0
; CHECK-NEXT:  v_wmma_f32_16x16x32_bf16 v[8:15], v[0:7], v[0:7], v[8:15]

; FLUSHALL-LABEL: region_loop:
; FLUSHALL:       v_mov_b64_e32 v[14:15], s[14:15]
; FLUSHALL-NEXT:  s_wait_dscnt 0x0
; FLUSHALL-NEXT:  s_wait_alu
; FLUSHALL-NEXT:  ; exact region begin

; TRUST-LABEL: region_loop:
; TRUST:       v_mov_b64_e32 v[14:15], s[14:15]
; TRUST-NEXT:  ; exact region begin
define amdgpu_kernel void @region_loop(ptr addrspace(3) %lds, ptr addrspace(1) %out, ptr addrspace(1) %in, i32 %n) {
entry:
  %g = load <8 x float>, ptr addrspace(1) %in
  %a0 = load <16 x bfloat>, ptr addrspace(3) %lds
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi <8 x float> [ %g, %entry ], [ %r, %loop ]
  %a = phi <16 x bfloat> [ %a0, %entry ], [ %a.n, %loop ]
  %p = getelementptr <16 x bfloat>, ptr addrspace(3) %lds, i32 %i
  %b = load <16 x bfloat>, ptr addrspace(3) %p
  call void @llvm.amdgcn.s.wait.dscnt(i16 0)
  %r = call <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat> %a, <16 x bfloat> %b, i16 0, <8 x float> %acc, i1 false, i1 false)
  %p2 = getelementptr <16 x bfloat>, ptr addrspace(3) %p, i32 1
  %a.n = load <16 x bfloat>, ptr addrspace(3) %p2
  %i.next = add i32 %i, 1
  %c = icmp slt i32 %i.next, %n
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.amdgcn.exact.region.end()
  %r2 = call <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat> %a.n, <16 x bfloat> %a.n, i16 0, <8 x float> %r, i1 false, i1 false)
  store <8 x float> %r2, ptr addrspace(1) %out
  ret void
}

; A TDM load issued before the region stays in flight into it with the
; default flags (tensorcnt inherited); flushing everything waits for it.
; CHECK-LABEL: tdm_inherit:
; CHECK:       tensor_load_to_lds
; CHECK-NOT:   s_wait_tensorcnt
; CHECK:       ; exact region begin (flags 509)
; CHECK-NEXT: .LBB1_1:
; CHECK-NEXT:  ; =>This Inner Loop Header
; CHECK-NEXT:  s_wait_tensorcnt 0x0
; CHECK-NEXT:  tensor_load_to_lds
; CHECK-NEXT:  s_add_co_i32
; CHECK-NEXT:  s_cmp_lt_i32
; CHECK-NEXT:  s_cbranch_scc1 .LBB1_1
; CHECK-NEXT: ; %bb.2:
; CHECK-NEXT:  ; exact region end
; FLUSHALL-LABEL: tdm_inherit:
; FLUSHALL:       tensor_load_to_lds
; FLUSHALL:       s_wait_tensorcnt 0x0
; FLUSHALL:       ; exact region begin
define amdgpu_kernel void @tdm_inherit(<4 x i32> inreg %d0, <8 x i32> inreg %d1, i32 %n) {
entry:
  call void @llvm.amdgcn.tensor.load.to.lds(<4 x i32> %d0, <8 x i32> %d1, <4 x i32> zeroinitializer, <4 x i32> zeroinitializer, <8 x i32> zeroinitializer, i32 0)
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  call void @llvm.amdgcn.s.wait.tensorcnt(i16 0)
  call void @llvm.amdgcn.tensor.load.to.lds(<4 x i32> %d0, <8 x i32> %d1, <4 x i32> zeroinitializer, <4 x i32> zeroinitializer, <8 x i32> zeroinitializer, i32 0)
  %i.n = add i32 %i, 1
  %c = icmp slt i32 %i.n, %n
  br i1 %c, label %loop, label %exit
exit:
  call void @llvm.amdgcn.exact.region.end()
  ret void
}

; Independent VALU work: outside a region it is fused into v_dual_* and given
; s_delay_alu; inside it stays as written.
; CHECK-LABEL: valu:
; CHECK:       ; exact region begin
; CHECK-NEXT: .LBB2_1:
; CHECK-NEXT:  ; =>This Inner Loop Header
; CHECK-NEXT:  v_mul_f32_e64 v0, v0, s0
; CHECK-NEXT:  v_add_f32_e64 v1, v1, s1
; CHECK-NEXT:  v_mul_f32_e64 v2, v0, s2
; CHECK-NEXT:  v_add_f32_e64 v1, v1, s3
; CHECK-NEXT:  v_add_f32_e64 v0, v2, v1
; CHECK-NEXT:  v_mul_f32_e64 v1, v1, v2
; CHECK-NEXT:  s_add_co_i32 s4, s4, 1
; CHECK-NEXT:  s_cmp_lt_i32 s4, s8
; CHECK-NEXT:  s_cbranch_scc1 .LBB2_1
; CHECK-NEXT: ; %bb.2:
; CHECK-NEXT:  ; exact region end
; CHECK-NEXT:  s_delay_alu
; CHECK-NEXT:  v_dual_mul_f32
; CHECK-LABEL: valu_noregion:
; CHECK:       .LBB3_1:
; CHECK:       v_dual_mul_f32 v0, s0, v0 :: v_dual_add_f32 v1, s1, v1
define amdgpu_kernel void @valu(ptr addrspace(1) %out, float %a, float %b, float %c, float %d, i32 %n) {
entry:
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %f = uitofp i32 %tid to float
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  %x = phi float [ %f, %entry ], [ %x3, %loop ]
  %y = phi float [ %f, %entry ], [ %y3, %loop ]
  %x1 = fmul float %x, %a
  %y1 = fadd float %y, %b
  %x2 = fmul float %x1, %c
  %y2 = fadd float %y1, %d
  %x3 = fadd float %x2, %y2
  %y3 = fmul float %y2, %x2
  %i.n = add i32 %i, 1
  %cc = icmp slt i32 %i.n, %n
  br i1 %cc, label %loop, label %exit
exit:
  call void @llvm.amdgcn.exact.region.end()
  %x4 = fmul float %x3, %a
  %y4 = fadd float %y3, %b
  %s = fadd float %x4, %y4
  store float %s, ptr addrspace(1) %out
  ret void
}

define amdgpu_kernel void @valu_noregion(ptr addrspace(1) %out, float %a, float %b, float %c, float %d, i32 %n) {
entry:
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %f = uitofp i32 %tid to float
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  %x = phi float [ %f, %entry ], [ %x3, %loop ]
  %y = phi float [ %f, %entry ], [ %y3, %loop ]
  %x1 = fmul float %x, %a
  %y1 = fadd float %y, %b
  %x2 = fmul float %x1, %c
  %y2 = fadd float %y1, %d
  %x3 = fadd float %x2, %y2
  %y3 = fmul float %y2, %x2
  %i.n = add i32 %i, 1
  %cc = icmp slt i32 %i.n, %n
  br i1 %cc, label %loop, label %exit
exit:
  %x4 = fmul float %x3, %a
  %y4 = fadd float %y3, %b
  %s = fadd float %x4, %y4
  store float %s, ptr addrspace(1) %out
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x()
declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()
declare void @llvm.amdgcn.s.wait.dscnt(i16)
declare void @llvm.amdgcn.s.wait.tensorcnt(i16)
declare void @llvm.amdgcn.tensor.load.to.lds(<4 x i32>, <8 x i32>, <4 x i32>, <4 x i32>, <8 x i32>, i32)
declare <8 x float> @llvm.amdgcn.wmma.f32.16x16x32.bf16.v8f32.v16bf16(<16 x bfloat>, <16 x bfloat>, i16, <8 x float>, i1, i1)
