; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 < %s | FileCheck %s

; "amdgpu-exact-asm"="true" makes the backend emit the instruction stream as
; selected: no waits, no hazard nops, no s_delay_alu, no s_clause, no VOPD, no
; s_set_vgpr_msb, no gfx1250 entry sequence, no VGPR dealloc message, and no
; machine scheduling. The same body without the attribute is the reference.
; VGPR MSBs are user-owned: see amdgpu-exact-asm-msb-err.ll and
; amdgpu-user-vgpr-msb*.mir.

declare i32 @llvm.amdgcn.workitem.id.x()
declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)
declare float @llvm.exp2.f32(float)

; CHECK-LABEL: {{^}}ref:
; CHECK: s_mov_b64 s[64:65], 0
; CHECK-NEXT: v_nop
; CHECK-NEXT: global_prefetch_b8 v0, s[64:65]
; CHECK: s_wait_kmcnt
; CHECK: s_clause
; CHECK: s_wait_loadcnt
; CHECK: v_exp_f32_e32
; CHECK-NEXT: v_nop
; CHECK: ;;#ASMSTART
; CHECK: s_sendmsg sendmsg(MSG_DEALLOC_VGPRS)
; CHECK-NEXT: s_endpgm
define amdgpu_kernel void @ref(ptr addrspace(1) %in, ptr addrspace(1) %out) #0 {
  call void @body(ptr addrspace(1) %in, ptr addrspace(1) %out)
  ret void
}

; CHECK-LABEL: {{^}}exact:
; CHECK-NEXT: ; %bb.0:
; CHECK-NEXT: s_load_b128 s[0:3], s[4:5], 0x0
; CHECK-NEXT: v_and_b32_e32 v0, 0x3ff, v0
; CHECK-NEXT: global_load_b32 v1, v0, s[0:1] scale_offset
; CHECK-NEXT: global_load_b32 v2, v0, s[0:1] offset:4096 scale_offset
; CHECK-NEXT: global_load_b32 v3, v0, s[0:1] offset:8192 scale_offset
; CHECK-NEXT: v_cmp_gt_f32_e32 vcc_lo, 0xc2fc0000, v1
; CHECK-NEXT: v_cndmask_b32_e64 v4, 0, 0x42800000, vcc_lo
; CHECK-NEXT: v_add_f32_e32 v1, v1, v4
; CHECK-NEXT: v_exp_f32_e32 v1, v1
; CHECK-NEXT: v_cndmask_b32_e64 v4, 0, 0xffffffc0, vcc_lo
; CHECK-NEXT: v_ldexp_f32 v1, v1, v4
; CHECK-NEXT: v_add_f32_e32 v1, v1, v2
; CHECK-NEXT: v_mul_f32_e32 v200, v1, v3
; CHECK-NEXT: v_add_f32_e32 v1, 1.0, v200
; CHECK-NEXT: global_store_b32 v0, v1, s[2:3] scale_offset
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: global_load_b32 v10, v0, s[0:1]
; CHECK-NEXT: s_wait_loadcnt 0x0
; CHECK-NEXT: v_add_nc_u32 v11, v10, v10
; CHECK-NEXT: s_set_vgpr_msb 0x55
; CHECK-NEXT: v_mov_b32 v1, v2
; CHECK-NEXT: s_set_vgpr_msb 0x5500
; CHECK-NEXT: .long 0xbf800000
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: s_endpgm
define amdgpu_kernel void @exact(ptr addrspace(1) %in, ptr addrspace(1) %out) #1 {
  call void @body(ptr addrspace(1) %in, ptr addrspace(1) %out)
  ret void
}

; Soft waits from the memory legalizer still become real waits, unmerged.
; CHECK-LABEL: {{^}}exact_fence:
; CHECK-NEXT: ; %bb.0:
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: s_wait_loadcnt 0x0
; CHECK-NEXT: s_wait_storecnt 0x0
; CHECK-NEXT: global_wb scope:SCOPE_DEV
; CHECK-NEXT: s_wait_loadcnt 0x0
; CHECK-NEXT: s_wait_storecnt 0x0
; CHECK-NEXT: s_wait_dscnt 0x0
; CHECK-NEXT: global_inv scope:SCOPE_DEV
; CHECK-NEXT: s_wait_loadcnt 0x0
; CHECK-NEXT: s_endpgm
define amdgpu_kernel void @exact_fence() #1 {
  call void asm sideeffect "", ""()
  fence syncscope("agent") acq_rel
  ret void
}

; Without waves-per-eu=1, s_delay_alu is inserted by default.
; CHECK-LABEL: {{^}}ref_alu:
; CHECK: s_delay_alu
; CHECK: s_endpgm
define amdgpu_kernel void @ref_alu(ptr addrspace(1) %p) #2 {
  call void @alu(ptr addrspace(1) %p)
  ret void
}

; CHECK-LABEL: {{^}}exact_alu:
; CHECK-NOT: s_delay_alu
; CHECK-NOT: v_dual_
; CHECK-NOT: s_wait_
; CHECK-NOT: s_clause
; CHECK-NOT: s_sendmsg
; CHECK: s_endpgm
define amdgpu_kernel void @exact_alu(ptr addrspace(1) %p) #3 {
  call void @alu(ptr addrspace(1) %p)
  ret void
}

define internal void @alu(ptr addrspace(1) %p) alwaysinline {
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %p0 = getelementptr float, ptr addrspace(1) %p, i32 %tid
  %p1 = getelementptr float, ptr addrspace(1) %p0, i32 1024
  %a = load float, ptr addrspace(1) %p0
  %b = load float, ptr addrspace(1) %p1
  %x = fadd float %a, 3.0
  %y = fmul float %b, 5.0
  %z = fadd float %x, %y
  %w = fmul float %z, %z
  store float %w, ptr addrspace(1) %p0
  ret void
}

define internal void @body(ptr addrspace(1) %in, ptr addrspace(1) %out) alwaysinline {
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %p0 = getelementptr float, ptr addrspace(1) %in, i32 %tid
  %p1 = getelementptr float, ptr addrspace(1) %p0, i32 1024
  %p2 = getelementptr float, ptr addrspace(1) %p0, i32 2048
  %a = load float, ptr addrspace(1) %p0
  %b = load float, ptr addrspace(1) %p1
  %c = load float, ptr addrspace(1) %p2
  %ea = call float @llvm.exp2.f32(float %a)
  %x = fadd float %ea, %b
  %y = fmul float %x, %c
  %yi = bitcast float %y to i32
  %hi = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %yi, i32 200, i32 1)
  %hf = bitcast i32 %hi to float
  %z = fadd float %hf, 1.0
  %q = getelementptr float, ptr addrspace(1) %out, i32 %tid
  store float %z, ptr addrspace(1) %q
  call void asm sideeffect "global_load_b32 v10, v0, $0\0A\09s_wait_loadcnt 0x0\0A\09v_add_nc_u32 v11, v10, v10\0A\09s_set_vgpr_msb 0x55\0A\09v_mov_b32 v1, v2\0A\09s_set_vgpr_msb 0x5500\0A\09.long 0xbf800000", "s,~{v10},~{v11},~{v257},~{v258}"(ptr addrspace(1) %in)
  ret void
}

attributes #0 = { "amdgpu-flat-work-group-size"="32,32" "amdgpu-waves-per-eu"="1,1" }
attributes #1 = { "amdgpu-flat-work-group-size"="32,32" "amdgpu-waves-per-eu"="1,1" "amdgpu-exact-asm"="true" }
attributes #2 = { "amdgpu-flat-work-group-size"="32,32" }
attributes #3 = { "amdgpu-flat-work-group-size"="32,32" "amdgpu-exact-asm"="true" }
