; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -o /dev/null < %s 2>&1 | FileCheck -check-prefix=ERR %s
; RUN: sed 's/"amdgpu-exact-asm"="true"/nounwind/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -o /dev/null 2>&1 | FileCheck -check-prefix=WARN %s
; RUN: sed 's/"amdgpu-exact-asm"="true"/nounwind/' %s | not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -o /dev/null -amdgpu-strict-pin-diag=error 2>&1 | FileCheck -check-prefix=ERR %s
; RUN: sed 's/"amdgpu-exact-asm"="true"/nounwind/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -o /dev/null -amdgpu-strict-pin-diag=none 2>&1 | FileCheck -check-prefix=NONE %s

; A strict llvm.amdgcn.sched.vgpr pin is a hard allocation constraint. Two
; values live at the same time are both strictly pinned to v10, so one of them
; cannot get it. That is an error in "amdgpu-exact-asm" functions, a warning
; by default otherwise (-amdgpu-strict-pin-diag=none|warning|error).

; ERR: error: {{.*}}in function conflict {{.*}}strict register pin not honoured: value pinned to v10 was allocated to $vgpr{{[0-9]+}}
; WARN: warning: {{.*}}in function conflict {{.*}}strict register pin not honoured: value pinned to v10 was allocated to $vgpr{{[0-9]+}}
; WARN-NOT: pin not honoured
; NONE-NOT: pin not honoured

declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)
declare i32 @llvm.amdgcn.workitem.id.x()

define amdgpu_kernel void @conflict() #0 {
  %t = call i32 @llvm.amdgcn.workitem.id.x()
  %a = mul i32 %t, 3
  %b = mul i32 %t, 5
  %pa = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 10, i32 1)
  %pb = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %b, i32 10, i32 1)
  call void asm sideeffect "; use $0 $1", "v,v"(i32 %pa, i32 %pb)
  ret void
}

; Honoured pins (including a 128-bit one) are silent (the WARN-NOT above).
define amdgpu_kernel void @honoured() #1 {
  %t = call i32 @llvm.amdgcn.workitem.id.x()
  %a = mul i32 %t, 3
  %pa = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 200, i32 1)
  %v = insertelement <4 x i32> poison, i32 %t, i32 0
  %pv = call <4 x i32> @llvm.amdgcn.sched.vgpr.v4i32(<4 x i32> %v, i32 20, i32 1)
  call void asm sideeffect "; use $0 $1", "v,v"(i32 %pa, <4 x i32> %pv)
  ret void
}
declare <4 x i32> @llvm.amdgcn.sched.vgpr.v4i32(<4 x i32>, i32, i32)

attributes #0 = { "amdgpu-exact-asm"="true" }
attributes #1 = { "amdgpu-waves-per-eu"="1,1" "amdgpu-flat-work-group-size"="1,32" }
