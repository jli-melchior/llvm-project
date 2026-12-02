; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck --check-prefix=MOVK %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-shrink-s-movk=false < %s | FileCheck --check-prefix=MOV %s

; -amdgpu-shrink-s-movk=false keeps "s_mov_b32 sN, <16-bit literal>" as selected.

; MOVK: s_movk_i32 s25, 0x1000
; MOV: s_mov_b32 s25, 0x1000
define amdgpu_kernel void @k() {
  %v = call i32 @llvm.amdgcn.sched.sgpr.i32(i32 4096, i32 25, i32 1)
  call void asm sideeffect "; use $0", "s"(i32 %v)
  ret void
}

declare i32 @llvm.amdgcn.sched.sgpr.i32(i32, i32, i32)
