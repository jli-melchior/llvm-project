; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck %s

; "amdgpu-exact-asm": strict exact-register pins (llvm.amdgcn.sched.vgpr)
;  * of one constant: each pin gets its own move-immediate, right at the pin,
;    in source order (not one shared move whose copies RA places anywhere);
;  * of a value that is already strictly pinned elsewhere: the pin is a copy
;    the author asked for; it stays untied, so the copy is emitted at the pin
;    and the source keeps its own register.

; CHECK-LABEL: pin_constants:
; CHECK:      s_set_vgpr_msb 0xff
; CHECK:      v_mov_b64_e32 v[0:1] /*v[768:769]*/, 0
; CHECK-NEXT: v_mov_b64_e32 v[2:3] /*v[770:771]*/, 0
; CHECK-NEXT: v_mov_b64_e32 v[4:5] /*v[772:773]*/, 0
; CHECK-NEXT: v_mov_b64_e32 v[6:7] /*v[774:775]*/, 0
; CHECK-NOT:  v_mov
; CHECK:      s_nop 0
define amdgpu_kernel void @pin_constants() #0 {
  call void asm sideeffect "s_set_vgpr_msb 0xff", ""()
  %z0 = call <2 x float> @llvm.amdgcn.sched.vgpr.v2f32(<2 x float> zeroinitializer, i32 768, i32 1)
  %z1 = call <2 x float> @llvm.amdgcn.sched.vgpr.v2f32(<2 x float> zeroinitializer, i32 770, i32 1)
  %z2 = call <2 x float> @llvm.amdgcn.sched.vgpr.v2f32(<2 x float> zeroinitializer, i32 772, i32 1)
  %z3 = call <2 x float> @llvm.amdgcn.sched.vgpr.v2f32(<2 x float> zeroinitializer, i32 774, i32 1)
  call void asm sideeffect "s_nop 0", ""()
  call void (...) @llvm.fake.use(<2 x float> %z0)
  call void (...) @llvm.fake.use(<2 x float> %z1)
  call void (...) @llvm.fake.use(<2 x float> %z2)
  call void (...) @llvm.fake.use(<2 x float> %z3)
  call void asm sideeffect "", ""()
  ret void
}

; CHECK-LABEL: pin_copy:
; CHECK:      s_set_vgpr_msb 0x40{{$}}
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: v_mov_b32_e32 v192 /*v448*/, v214
; CHECK-NEXT: v_mov_b32_e32 v196 /*v452*/, v214
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: s_set_vgpr_msb 0x4000
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: ds_load_b32 v1, v214 offset:16
; CHECK-NOT:  v_mov
; CHECK:      s_endpgm
define amdgpu_kernel void @pin_copy() #0 {
  %a = call i32 asm sideeffect "", "={v214}"()
  %p = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 214, i32 1)
  call void asm sideeffect "s_set_vgpr_msb 0x40", ""()
  %c1 = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %p, i32 448, i32 1)
  %c2 = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %p, i32 452, i32 1)
  call void asm sideeffect "s_set_vgpr_msb 0x4000", ""()
  %ptr = inttoptr i32 %p to ptr addrspace(3)
  %g = getelementptr i8, ptr addrspace(3) %ptr, i32 16
  %v = load i32, ptr addrspace(3) %g
  %vp = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %v, i32 1, i32 1)
  call void (...) @llvm.fake.use(i32 %vp)
  call void (...) @llvm.fake.use(i32 %c1)
  call void (...) @llvm.fake.use(i32 %c2)
  call void asm sideeffect "", ""()
  ret void
}

declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)
declare <2 x float> @llvm.amdgcn.sched.vgpr.v2f32(<2 x float>, i32, i32)

attributes #0 = { "amdgpu-exact-asm"="true" "amdgpu-waves-per-eu"="1,1" "amdgpu-flat-work-group-size"="1,128" }
