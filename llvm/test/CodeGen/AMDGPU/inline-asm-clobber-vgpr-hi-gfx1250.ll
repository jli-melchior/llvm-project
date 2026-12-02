; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s 2>&1 | FileCheck %s

; On gfx1250 inline asm operands are limited to v0-v255, but a clobber is never
; encoded. Clobbers of v256+ (for asm that switches VGPR MSBs itself) must be
; kept so the kernel descriptor accounts for them.

; CHECK-LABEL: {{^}}clobber_v1023:
; CHECK: .amdhsa_next_free_vgpr 1024
define amdgpu_kernel void @clobber_v1023() #0 {
  call void asm sideeffect "s_set_vgpr_msb 0xff\0A\09v_mov_b32 v255, 0\0A\09s_set_vgpr_msb 0xff00", "~{v1023}"()
  ret void
}

; CHECK-LABEL: {{^}}clobber_v300_range:
; CHECK: .amdhsa_next_free_vgpr 304
define amdgpu_kernel void @clobber_v300_range() #1 {
  call void asm sideeffect "s_nop 0", "~{v[300:303]}"()
  ret void
}

attributes #0 = { "amdgpu-flat-work-group-size"="128,128" "amdgpu-waves-per-eu"="1,1" }
attributes #1 = { "amdgpu-flat-work-group-size"="32,32" }
