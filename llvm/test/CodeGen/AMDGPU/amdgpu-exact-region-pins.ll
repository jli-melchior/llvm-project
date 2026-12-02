; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s 2>&1 | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-exact-region-shrink-addk < %s 2>&1 | FileCheck -check-prefix=ADDK %s

; Register pins in a function with an exact region (Step 7c of the
; flydsl-same-as-asm work: the PyGcn main loop in an otherwise normal kernel).
;
; 1. A strict pin of a value that is itself strictly pinned elsewhere is a copy
;    the author asked for (here: an LDS address in bank 0 and its copy in MSB
;    bank 1, made before the region). It stays untied outside the region too,
;    so the source keeps its own register instead of being re-hinted to the
;    copy's.
; 2. The SP (s32) is not reserved in a call-free kernel with exact regions, so
;    a descriptor can be pinned to s[28:35].
; 3. -amdgpu-exact-region-shrink-addk: s_add_co_i32 sX, sX, imm16 inside the
;    region becomes s_addk_co_i32 (the encoding hand-written loops use).

; CHECK-NOT:   strict register pin not honoured
; CHECK-LABEL: pins:
; CHECK:       v_mov_b32_e32 v192 /*v448*/, v214
; CHECK:       ; exact region begin (flags 509)
; CHECK:       ; use s[28:35]
; CHECK:       ds_load_b32 v{{[0-9]+}}, v214
; CHECK:       s_set_vgpr_msb 1
; CHECK:       ds_load_b32 v{{[0-9]+}}, v192 /*v448*/ offset:16
; CHECK:       s_add_co_i32 [[K:s[0-9]+]], [[K]], 0x80
; CHECK:       ; exact region end

; ADDK-LABEL: pins:
; ADDK:       ; exact region begin (flags 509)
; ADDK:       s_addk_co_i32 s{{[0-9]+}}, 0x80
; ADDK:       ; exact region end
define amdgpu_kernel void @pins(ptr addrspace(1) %out, <8 x i32> inreg %d, i32 %n) #0 {
entry:
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %a = shl i32 %tid, 4
  %p0 = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 214, i32 1)
  %p1 = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %p0, i32 448, i32 1)
  %dp = call <8 x i32> @llvm.amdgcn.sched.sgpr.v8i32(<8 x i32> %d, i32 28, i32 1)
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop

loop:
  %k = phi i32 [ 0, %entry ], [ %k.next, %loop ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %loop ]
  call void asm sideeffect "; use $0", "s"(<8 x i32> %dp)
  %q0 = inttoptr i32 %p0 to ptr addrspace(3)
  %v0 = load volatile i32, ptr addrspace(3) %q0
  call void asm sideeffect "s_set_vgpr_msb 1", ""()
  %a1 = add i32 %p1, 16
  %q1 = inttoptr i32 %a1 to ptr addrspace(3)
  %v1 = load volatile i32, ptr addrspace(3) %q1
  call void asm sideeffect "s_set_vgpr_msb 0", ""()
  call void @llvm.amdgcn.s.wait.dscnt(i16 0)
  %s = add i32 %v0, %v1
  %acc.next = add i32 %acc, %s
  %k.next = add nsw i32 %k, 128
  %c = icmp slt i32 %k.next, %n
  br i1 %c, label %loop, label %exit

exit:
  call void @llvm.amdgcn.exact.region.end()
  store i32 %acc.next, ptr addrspace(1) %out
  ret void
}

declare i32 @llvm.amdgcn.workitem.id.x()
declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32 immarg, i32 immarg)
declare <8 x i32> @llvm.amdgcn.sched.sgpr.v8i32(<8 x i32>, i32 immarg, i32 immarg)
declare void @llvm.amdgcn.s.wait.dscnt(i16 immarg)
declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()

attributes #0 = { "amdgpu-flat-work-group-size"="128,128" "amdgpu-waves-per-eu"="1,1" }
