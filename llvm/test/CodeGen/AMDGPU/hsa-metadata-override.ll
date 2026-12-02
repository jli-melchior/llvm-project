; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 < %s | FileCheck %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -filetype=obj < %s | llvm-readobj --notes - | FileCheck %s
; RUN: sed '/^!amdgpu.hsa.metadata.override/d' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 | FileCheck --check-prefix=NOOVR %s
; RUN: sed 's/^!0 = .*/!0 = !{!"[1, 2]"}/' %s | not llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -o /dev/null 2>&1 | FileCheck --check-prefix=BAD %s

; !amdgpu.hsa.metadata.override holds a YAML map merged into the generated HSA
; metadata after all values are resolved: top-level keys replace the generated
; ones, and each "amdhsa.kernels" entry replaces or adds keys of the generated
; kernel with the same .name. Other kernels and keys are left alone.

; CHECK-DAG: amdhsa.target: {{'?}}amdgcn-amd-amdhsa--gfx1250
; CHECK-DAG: .name: k_override
; CHECK-DAG: .sgpr_count: 106
; CHECK-DAG: .workgroup_processor_mode: 1
; CHECK-DAG: .vgpr_count: 1024
; CHECK-DAG: .name: k_plain
; CHECK-NOT: .sgpr_count: 106

; NOOVR: amdhsa.target: amdgcn-amd-amdhsa-unknown-gfx1250
; NOOVR-NOT: .workgroup_processor_mode

; BAD: LLVM ERROR: amdgpu.hsa.metadata.override is not a YAML map

define amdgpu_kernel void @k_override() {
  call void asm sideeffect "s_nop 0", "~{s10}"()
  ret void
}

define amdgpu_kernel void @k_plain() {
  call void asm sideeffect "s_nop 0", "~{s10}"()
  ret void
}

!amdgpu.hsa.metadata.override = !{!0}
!0 = !{!"{amdhsa.target: 'amdgcn-amd-amdhsa--gfx1250', amdhsa.kernels: [{.name: k_override, .sgpr_count: 106, .vgpr_count: 1024, .workgroup_processor_mode: 1}]}"}
