; RUN: opt -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -passes='default<O2>' -S < %s | FileCheck %s
; RUN: opt -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -passes=licm -S < %s | FileCheck -check-prefix=LICM %s

; With an AMDGPU target the O2 pipeline gives a function with an exact region
; "keep-code-layout" at pipeline start, and LICM leaves its loops alone: the
; invariant address add stays in the region loop (where the DS offset folds)
; instead of being hoisted before the region. Without the attribute (plain
; -passes=licm on @no_region) it is hoisted as usual.

; CHECK-LABEL: define amdgpu_kernel void @region(
; CHECK-SAME:  #[[ATTR:[0-9]+]]
; CHECK:       loop:
; CHECK-NEXT:  %i = phi
; CHECK-NEXT:  %acc = phi
; CHECK-NEXT:  %a = add i32 %base, 4096
; CHECK:       attributes #[[ATTR]] = {{.*}}"keep-code-layout"
define amdgpu_kernel void @region(ptr addrspace(3) %lds, ptr addrspace(1) %out, i32 %base, i32 %n) {
entry:
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %loop ]
  %a = add i32 %base, 4096
  %p = inttoptr i32 %a to ptr addrspace(3)
  %v = load volatile i32, ptr addrspace(3) %p
  %acc.next = add i32 %acc, %v
  %i.next = add i32 %i, 1
  %c = icmp slt i32 %i.next, %n
  br i1 %c, label %loop, label %exit, !llvm.loop !0

exit:
  call void @llvm.amdgcn.exact.region.end()
  store i32 %acc.next, ptr addrspace(1) %out
  ret void
}

; LICM-LABEL: define amdgpu_kernel void @no_region(
; LICM: entry:
; LICM: %a = add i32 %base, 4096
; LICM: loop:
define amdgpu_kernel void @no_region(ptr addrspace(3) %lds, ptr addrspace(1) %out, i32 %base, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %acc = phi i32 [ 0, %entry ], [ %acc.next, %loop ]
  %a = add i32 %base, 4096
  %p = inttoptr i32 %a to ptr addrspace(3)
  %v = load volatile i32, ptr addrspace(3) %p
  %acc.next = add i32 %acc, %v
  %i.next = add i32 %i, 1
  %c = icmp slt i32 %i.next, %n
  br i1 %c, label %loop, label %exit

exit:
  store i32 %acc.next, ptr addrspace(1) %out
  ret void
}

declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()

!0 = distinct !{!0, !1}
!1 = !{!"llvm.loop.unroll.disable"}
