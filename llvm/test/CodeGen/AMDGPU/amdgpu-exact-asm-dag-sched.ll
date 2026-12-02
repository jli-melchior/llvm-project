; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -pre-RA-sched=list-burr -enable-misched=0 < %s | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -pre-RA-sched=fast -enable-misched=0 < %s | FileCheck -check-prefix=EXACT %s

; "amdgpu-exact-asm" always uses the "source" SelectionDAG scheduler, so the
; instructions keep IR order whatever -pre-RA-sched says. (Other DAG
; schedulers also move values away from the order strict register pins were
; written for.) Without the attribute, list-burr sinks each mul to its use.

declare i32 @llvm.amdgcn.workitem.id.x()

; CHECK-LABEL: {{^}}exact:
; CHECK: v_mul_u32_u24_e32 v{{[0-9]+}}, 3,
; CHECK-NEXT: v_mul_u32_u24_e32 v{{[0-9]+}}, 5,
; CHECK-NEXT: v_mul_u32_u24_e32 v{{[0-9]+}}, 7,
; CHECK-NEXT: ;;#ASMSTART
; EXACT-LABEL: {{^}}exact:
; EXACT: v_mul_u32_u24_e32 v{{[0-9]+}}, 3,
; EXACT-NEXT: v_mul_u32_u24_e32 v{{[0-9]+}}, 5,
; EXACT-NEXT: v_mul_u32_u24_e32 v{{[0-9]+}}, 7,
; EXACT-NEXT: ;;#ASMSTART
define amdgpu_kernel void @exact() #0 {
  %t = call i32 @llvm.amdgcn.workitem.id.x()
  %a = mul i32 %t, 3
  %b = mul i32 %t, 5
  %c = mul i32 %t, 7
  call void asm sideeffect "; use $0", "v"(i32 %c)
  call void asm sideeffect "; use $0", "v"(i32 %b)
  call void asm sideeffect "; use $0", "v"(i32 %a)
  ret void
}

; CHECK-LABEL: {{^}}reference:
; CHECK: v_mul_u32_u24_e32 v{{[0-9]+}}, 7,
; CHECK-NEXT: ;;#ASMSTART
; CHECK: v_mul_u32_u24_e32 v{{[0-9]+}}, 5,
; CHECK-NEXT: ;;#ASMSTART
; CHECK: v_mul_u32_u24_e32 v{{[0-9]+}}, 3,
; CHECK-NEXT: ;;#ASMSTART
define amdgpu_kernel void @reference() {
  %t = call i32 @llvm.amdgcn.workitem.id.x()
  %a = mul i32 %t, 3
  %b = mul i32 %t, 5
  %c = mul i32 %t, 7
  call void asm sideeffect "; use $0", "v"(i32 %c)
  call void asm sideeffect "; use $0", "v"(i32 %b)
  call void asm sideeffect "; use $0", "v"(i32 %a)
  ret void
}

attributes #0 = { "amdgpu-exact-asm"="true" }
