; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 < %s | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -amdgpu-scalar-addsub-u32 -amdgpu-scalar-cselect-b64 < %s | FileCheck -check-prefix=OPT %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -verify-machineinstrs -o /dev/null < %s

; Scalar selection under "amdgpu-exact-asm" (or the two cl::opts):
; - a uniform i32 add/sub without nsw selects s_add_co_u32/s_sub_co_u32
;   (S_ADD_U32/S_SUB_U32; same result, only SCC differs). With nsw it keeps
;   s_add_co_i32/s_sub_co_i32 (also the only form SIShrinkInstructions turns
;   into s_addk_co_i32).
;   llvm.uadd.with.overflow with an unused carry is folded to a plain add, so
;   there is no IR-only way to get the _u32 form.
; - a uniform i64 / <2 x i32> select is one s_cselect_b64 instead of two
;   s_cselect_b32.
; Values that end up in VGPRs still move to the VALU (v_add_nc_u32,
; v_cndmask_b32).

; CHECK-LABEL: {{^}}exact:
; CHECK: s_add_co_u32 [[A:s[0-9]+]], s8, s9
; CHECK-NEXT: s_sub_co_u32 [[B:s[0-9]+]], [[A]], s10
; CHECK-NEXT: s_add_co_i32 [[C:s[0-9]+]], [[B]], s11
; CHECK-NEXT: s_sub_co_i32 [[D:s[0-9]+]], [[C]], s9
; CHECK-NEXT: s_xor_b32 [[E:s[0-9]+]], [[D]], s10
; CHECK-NEXT: s_add_co_i32 [[F:s[0-9]+]], [[E]], 0x3e8
; CHECK-NEXT: s_cmp_lt_i32 [[F]], s10
; CHECK-NEXT: s_cselect_b64 s[{{[0-9]+:[0-9]+}}], s[12:13], s[14:15]
; CHECK-NEXT: s_cselect_b64 s[{{[0-9]+:[0-9]+}}], s[12:13], 0
; CHECK-NOT: s_cselect_b32
; CHECK: ;;#ASMSTART
define amdgpu_kernel void @exact(i32 inreg %a, i32 inreg %b, i32 inreg %c, i32 inreg %pad, i64 inreg %x, i64 inreg %y) #0 {
  %s = add i32 %a, %b
  %t = sub i32 %s, %c
  %u = add nsw i32 %t, %pad
  %v = sub nsw i32 %u, %b
  %m = xor i32 %v, %c
  %w = add nsw i32 %m, 1000
  %cc = icmp slt i32 %w, %c
  %sel = select i1 %cc, i64 %x, i64 %y
  %xv = bitcast i64 %x to <2 x i32>
  %sel2 = select i1 %cc, <2 x i32> %xv, <2 x i32> zeroinitializer
  call void asm sideeffect "; use $0 $1 $2", "s,s,s"(i32 %w, i64 %sel, <2 x i32> %sel2)
  ret void
}

; Without the attribute (and without the options) the default forms are kept.
; CHECK-LABEL: {{^}}default:
; CHECK: s_add_co_i32
; CHECK: s_sub_co_i32
; CHECK: s_cselect_b32
; CHECK: s_cselect_b32
; OPT-LABEL: {{^}}default:
; OPT: s_add_co_u32
; OPT: s_sub_co_u32
; OPT: s_cselect_b64
; OPT-NOT: s_cselect_b32
; OPT: ;;#ASMSTART
define amdgpu_kernel void @default(i32 inreg %a, i32 inreg %b, i32 inreg %c, i32 inreg %pad, i64 inreg %x, i64 inreg %y) {
  %s = add i32 %a, %b
  %t = sub i32 %s, %c
  %cc = icmp slt i32 %t, %c
  %sel = select i1 %cc, i64 %x, i64 %y
  call void asm sideeffect "; use $0 $1", "s,s"(i32 %t, i64 %sel)
  ret void
}

; A uniform add/select whose input is loaded into a VGPR is moved to the VALU.
; CHECK-LABEL: {{^}}exact_to_valu:
; CHECK: global_load_b32 [[L:v[0-9]+]]
; CHECK: v_add_nc_u32_e32 [[V:v[0-9]+]], s9, [[L]]
; CHECK: v_subrev_nc_u32_e32 v{{[0-9]+}}, s8, [[V]]
; CHECK: global_load_b64
; CHECK: v_cndmask_b32
; CHECK: v_cndmask_b32
define amdgpu_kernel void @exact_to_valu(i32 inreg %a, i32 inreg %b, ptr addrspace(1) inreg %p, i64 inreg %y, ptr addrspace(1) inreg %q) #0 {
  %v = load volatile i32, ptr addrspace(1) %p
  %w = add i32 %v, %b
  %z = sub i32 %w, %a
  %x2 = load volatile i64, ptr addrspace(1) %p
  %cc = icmp eq i32 %a, %b
  %sel = select i1 %cc, i64 %x2, i64 %y
  store volatile i32 %z, ptr addrspace(1) %q
  store volatile i64 %sel, ptr addrspace(1) %q
  ret void
}

attributes #0 = { "amdgpu-exact-asm"="true" }
