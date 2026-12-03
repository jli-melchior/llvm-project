; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=null < %s 2>&1 | FileCheck %s

; Outside an exact region the VGPR MSB mode belongs to the compiler.
; CHECK: error: {{.*}}llvm.amdgcn.s.set.vgpr.msb outside an exact region
define amdgpu_kernel void @msb_outside() {
  call void @llvm.amdgcn.s.set.vgpr.msb(i32 85)
  ret void
}

declare void @llvm.amdgcn.s.set.vgpr.msb(i32 immarg)
