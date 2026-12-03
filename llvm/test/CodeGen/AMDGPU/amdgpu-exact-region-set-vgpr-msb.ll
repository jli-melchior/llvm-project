; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck %s

; llvm.amdgcn.s.set.vgpr.msb selects to s_set_vgpr_msb. Inside an exact region
; the author owns the mode and the backend checks operands against it.

; CHECK-LABEL: msb_in_region:
; CHECK:       ; exact region begin
; CHECK:       s_set_vgpr_msb 0x55
; CHECK-NEXT:  ;;#ASMSTART
; CHECK-NEXT:  v_mov_b32 v0, v1
; CHECK-NEXT:  ;;#ASMEND
; CHECK-NEXT:  s_set_vgpr_msb 0x5500
; An immediate with bit 15 set prints as written, not sign-extended.
; CHECK-NEXT:  s_set_vgpr_msb 0xc00b
; CHECK-NEXT:  s_set_vgpr_msb 0xc000{{$|[[:space:]]}}
; CHECK-NEXT:  ; exact region end
define amdgpu_kernel void @msb_in_region() #0 {
entry:
  call void @llvm.amdgcn.exact.region.begin(i32 1023)
  call void @llvm.amdgcn.s.set.vgpr.msb(i32 85)
  call void asm sideeffect "v_mov_b32 v0, v1", ""()
  call void @llvm.amdgcn.s.set.vgpr.msb(i32 21760)
  call void @llvm.amdgcn.s.set.vgpr.msb(i32 49163)
  call void @llvm.amdgcn.s.set.vgpr.msb(i32 49152)
  call void @llvm.amdgcn.exact.region.end()
  ret void
}

declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()
declare void @llvm.amdgcn.s.set.vgpr.msb(i32 immarg)

attributes #0 = { "amdgpu-waves-per-eu"="1,1" }
