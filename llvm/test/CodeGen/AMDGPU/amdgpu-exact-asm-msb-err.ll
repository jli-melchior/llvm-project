; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -filetype=null < %s 2>&1 | FileCheck %s

; In "amdgpu-exact-asm" functions VGPR MSBs are user-owned: no s_set_vgpr_msb is
; inserted, so compiler-selected code that needs v256+ without a matching user
; switch is an error instead of being silently mis-encoded as v44.

; CHECK: error: {{.*}}in function exact_hi {{.*}}: user-owned VGPR MSB: operand dst needs MSB 1 but the current s_set_vgpr_msb mode (0x0) has dst=0 in: $vgpr300 = V_{{.*}}
; CHECK: error: {{.*}}in function exact_hi {{.*}}: user-owned VGPR MSB: operand src1 needs MSB 1 but the current s_set_vgpr_msb mode (0x0) has src1=0 in: {{.*}}V_ADD_F32_e32 1065353216, {{.*}}$vgpr300
; CHECK-NOT: error

declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)

define amdgpu_kernel void @exact_hi(ptr addrspace(1) %p) #0 {
  %a = load float, ptr addrspace(1) %p
  %y = fmul float %a, %a
  %yi = bitcast float %y to i32
  %hi = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %yi, i32 300, i32 1)
  %hf = bitcast i32 %hi to float
  %z = fadd float %hf, 1.0
  store float %z, ptr addrspace(1) %p
  ret void
}

attributes #0 = { "amdgpu-flat-work-group-size"="32,32" "amdgpu-waves-per-eu"="1,1" "amdgpu-exact-asm"="true" }
