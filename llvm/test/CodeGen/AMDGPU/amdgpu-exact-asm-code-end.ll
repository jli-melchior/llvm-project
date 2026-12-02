; RUN: sed 's/ATTR/"amdgpu-exact-asm"="true"/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 | FileCheck --check-prefix=EXACT %s
; RUN: sed 's/ATTR/"amdgpu-exact-asm"="false"/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 | FileCheck --check-prefix=DEFAULT %s
; RUN: sed 's/ATTR/"amdgpu-exact-asm"="true"/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=obj -o %t.exact.o
; RUN: llvm-readobj -S %t.exact.o | FileCheck --check-prefix=EXACT-OBJ %s
; RUN: llvm-objdump -h %t.exact.o | FileCheck --check-prefix=EXACT-SIZE %s
; RUN: sed 's/ATTR/"amdgpu-exact-asm"="false"/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=obj -o %t.default.o
; RUN: llvm-readobj -S %t.default.o | FileCheck --check-prefix=DEFAULT-OBJ %s

; When every function in the module is "amdgpu-exact-asm", .text holds only
; the functions: no s_code_end padding after the last function and no empty
; .AMDGPU.gpr_maximums section (its .set symbols are still emitted).

; EXACT-LABEL: {{^}}k1:
; EXACT: s_endpgm
; EXACT-NOT: .p2alignl
; EXACT-NOT: .fill
; EXACT-NOT: .AMDGPU.gpr_maximums
; EXACT: .set amdgpu.max_num_vgpr

; DEFAULT-LABEL: {{^}}k1:
; DEFAULT: .p2alignl 7, 3214868480
; DEFAULT-NEXT: .fill 96, 4, 3214868480
; DEFAULT: .section .AMDGPU.gpr_maximums
; DEFAULT-NEXT: .set amdgpu.max_num_vgpr

; EXACT-OBJ-NOT: .AMDGPU.gpr_maximums
; DEFAULT-OBJ: .AMDGPU.gpr_maximums

; k0 is aligned to 256 and is 8 bytes (asm s_nop + s_endpgm), k1 is 8 bytes
; at 0x100: .text is exactly 0x108 bytes.
; EXACT-SIZE: .text 00000108

define amdgpu_kernel void @k0() #0 {
  call void asm sideeffect "s_nop 0", ""()
  ret void
}

define amdgpu_kernel void @k1() #0 {
  call void asm sideeffect "s_nop 0", ""()
  ret void
}

declare void @decl() #0

attributes #0 = { ATTR }
