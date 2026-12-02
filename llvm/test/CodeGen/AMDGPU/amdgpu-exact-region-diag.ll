; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -o /dev/null < %s 2>&1 | FileCheck %s
; RUN: not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-exact-region-diag=warning -o /dev/null < %s 2>&1 | FileCheck -check-prefix=WARN %s

; Diagnostics of exact regions:
;  - copies, spills and reloads the register allocator puts inside a region
;    (here: two loop-carried values that swap each iteration) are errors
;    (-amdgpu-exact-region-diag=error|warning|none);
;  - a region must be entered only through begin: a begin inside the loop
;    makes the header reachable from inside and outside the region;
;  - strict register pins inside a region are hard (error), as in
;    "amdgpu-exact-asm" functions.

; CHECK: error: {{.*}}in function swap {{.*}}: exact region: register allocator copy inside the region:
; CHECK: error: {{.*}}in function begin_in_loop {{.*}}: exact region: block is reached both from inside and from outside a region
; CHECK: error: {{.*}}in function pin_conflict {{.*}}: exact region: spill or reload inside the region:
; CHECK: error: {{.*}}in function pin_conflict {{.*}}: strict register pin not honoured: value pinned to v10
; WARN: warning: {{.*}}in function swap {{.*}}: exact region: register allocator copy inside the region:


define amdgpu_kernel void @swap(ptr addrspace(1) %out, i32 %n) {
entry:
  %tid = call i32 @llvm.amdgcn.workitem.id.x()
  %t2 = mul i32 %tid, 7
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  %a = phi i32 [ %tid, %entry ], [ %b, %loop ]
  %b = phi i32 [ %t2, %entry ], [ %a, %loop ]
  %i.n = add i32 %i, 1
  %cc = icmp slt i32 %i.n, %n
  br i1 %cc, label %loop, label %exit
exit:
  call void @llvm.amdgcn.exact.region.end()
  %s = sub i32 %a, %b
  store i32 %s, ptr addrspace(1) %out
  ret void
}

define amdgpu_kernel void @begin_in_loop(ptr addrspace(1) %out, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.n, %loop ]
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  %i.n = add i32 %i, 1
  %cc = icmp slt i32 %i.n, %n
  br i1 %cc, label %loop, label %exit
exit:
  call void @llvm.amdgcn.exact.region.end()
  store i32 %i.n, ptr addrspace(1) %out
  ret void
}

define amdgpu_kernel void @pin_conflict() {
entry:
  %t = call i32 @llvm.amdgcn.workitem.id.x()
  call void @llvm.amdgcn.exact.region.begin(i32 509)
  %a = mul i32 %t, 3
  %b = mul i32 %t, 5
  %pa = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %a, i32 10, i32 1)
  %pb = call i32 @llvm.amdgcn.sched.vgpr.i32(i32 %b, i32 10, i32 1)
  call void asm sideeffect "; use $0 $1", "v,v"(i32 %pa, i32 %pb)
  call void @llvm.amdgcn.exact.region.end()
  ret void
}

declare i32 @llvm.amdgcn.sched.vgpr.i32(i32, i32, i32)
declare i32 @llvm.amdgcn.workitem.id.x()
declare void @llvm.amdgcn.exact.region.begin(i32 immarg)
declare void @llvm.amdgcn.exact.region.end()
