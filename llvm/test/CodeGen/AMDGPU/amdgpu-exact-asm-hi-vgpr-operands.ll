; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=null %s 2>&1 | FileCheck --check-prefix=DEFAULT %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-asm-hi-vgpr-operands < %s | FileCheck %s

; {vN} asm operand constraints with N >= 256 are rejected by default (the asm
; text could not encode them without s_set_vgpr_msb).  With
; -amdgpu-asm-hi-vgpr-operands the author owns the MSB mode: here an empty asm
; "reads" v969 (an LDS address kept in bank 3) and v[896:911], and the
; FlyDSL-style load uses it directly (offset folded, no copy).

; DEFAULT: error: could not allocate output register for constraint '{v969}'

; CHECK-LABEL: hi_vgpr_read:
; CHECK:      s_set_vgpr_msb 3
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: ds_load_b32 v202, v201 /*v969*/ offset:256
; CHECK:      ;;#ASMSTART
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: ; use v[128:143] /*v[896:911]*/
; CHECK-NEXT: ;;#ASMEND
; CHECK-NOT:  v_mov
; CHECK:      s_endpgm
define amdgpu_kernel void @hi_vgpr_read() #0 {
  call void asm sideeffect "s_set_vgpr_msb 3", ""()
  %a = call i32 asm sideeffect "", "={v969}"()
  %ap = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 969, i32 1)
  %ptr = inttoptr i32 %ap to ptr addrspace(3)
  %g = getelementptr i8, ptr addrspace(3) %ptr, i32 256
  %v = load i32, ptr addrspace(3) %g
  %vp = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %v, i32 202, i32 1)
  call void (...) @llvm.fake.use(i32 %vp)
  %f = call <16 x i32> asm sideeffect "", "={v[896:911]}"()
  call void asm sideeffect "; use $0", "{v[896:911]}"(<16 x i32> %f)
  call void asm sideeffect "", ""()
  ret void
}

declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)

attributes #0 = { "amdgpu-exact-asm"="true" "amdgpu-waves-per-eu"="1,1" "amdgpu-flat-work-group-size"="1,128" }
