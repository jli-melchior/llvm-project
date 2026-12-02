; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck --check-prefixes=GCN,GFX12 %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1100 < %s | FileCheck --check-prefixes=GCN,GFX11 %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=obj < %s -o %t.o
; RUN: llvm-objdump -s -j .rodata %t.o | FileCheck --check-prefix=OBJ %s

; "amdgpu-inst-pref-size"="N" replaces the inst_pref_size computed from the
; code size with N, clamped to the width of the field (8 bits on GFX12+, 6 bits
; on GFX11).

; GCN-LABEL: .amdhsa_kernel computed
; GFX12: .amdhsa_inst_pref_size ((instprefsize(.Lfunc_end0-computed)<<4)&4080)>>4
; GFX11: .amdhsa_inst_pref_size ((instprefsize(.Lfunc_end0-computed)<<4)&1008)>>4
define amdgpu_kernel void @computed() {
  ret void
}

; GCN-LABEL: .amdhsa_kernel zero
; GCN: .amdhsa_inst_pref_size 0{{$}}
define amdgpu_kernel void @zero() "amdgpu-inst-pref-size"="0" {
  ret void
}

; GCN-LABEL: .amdhsa_kernel three
; GCN: .amdhsa_inst_pref_size 3{{$}}
define amdgpu_kernel void @three() "amdgpu-inst-pref-size"="3" {
  ret void
}

; GCN-LABEL: .amdhsa_kernel clamped
; GFX12: .amdhsa_inst_pref_size 255{{$}}
; GFX11: .amdhsa_inst_pref_size 63{{$}}
define amdgpu_kernel void @clamped() "amdgpu-inst-pref-size"="1000" {
  ret void
}

; COMPUTE_PGM_RSRC3 is at offset 0x2c of each 64-byte KD (KDs at 0x0, 0x40,
; 0x80, 0xc0); inst_pref_size is bits [11:4].
; computed: 1 cache line (0x10); zero: 0; three: 0x30; clamped: 255 (0xff0).
; OBJ: 0020 00000000 00000000 00000000 10000000
; OBJ: 0060 00000000 00000000 00000000 00000000
; OBJ: 00a0 00000000 00000000 00000000 30000000
; OBJ: 00e0 00000000 00000000 00000000 f00f0000
