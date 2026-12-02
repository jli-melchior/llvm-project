; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 < %s | FileCheck %s
; RUN: sed 's/"amdgpu-exact-asm"="true"/nounwind/' %s | llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 | FileCheck -check-prefix=DEFAULT %s
; RUN: llc -mtriple=amdgcn-amd-amdhsa -mcpu=gfx1250 -amdgpu-xnack=0 -stop-after=amdgpu-isel < %s | FileCheck -check-prefix=ATTR %s

; "amdgpu-exact-asm" implies "keep-code-layout": blocks are emitted in IR
; order and instructions stay in their blocks. FixIrreducible, UnifyLoopExits,
; StructurizeCFG, FlattenCFG, Sink, LICM, CodeGenPrepare, early/late tail
; duplication, MachineLICM, MachineSink (+post-RA), MachineCSE PRE, branch
; folding, (early) if-conversion, block placement and SIOptimizeExecMasking
; (+PreRA) leave such functions alone. Branches written as asm goto (callbr)
; keep their compare and polarity; an IR branch to a block that is not next
; becomes s_branch, one to the next block falls through.

; ATTR: attributes #{{[0-9]+}} = { {{.*}}"amdgpu-exact-asm"="true"{{.*}}"keep-code-layout"

; Not sunk into %then (the default pipeline sinks it).
; CHECK-LABEL: {{^}}sink:
; CHECK: s_mul_i32 [[M:s[0-9]+]], s8, s9
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: s_cmp_eq_u32 s8, 0
; CHECK-NEXT: s_cbranch_scc1
; DEFAULT-LABEL: {{^}}sink:
; DEFAULT: s_cbranch_scc1
; DEFAULT-NEXT: ;;#ASMEND
; DEFAULT-NEXT: ; %bb.1:
; DEFAULT-NEXT: s_mul_i32
define amdgpu_kernel void @sink(i32 inreg %a, i32 inreg %b) #0 {
entry:
  %m = mul i32 %a, %b
  callbr void asm sideeffect "s_cmp_eq_u32 $0, 0\0A\09s_cbranch_scc1 ${1:l}", "s,!i"(i32 %a) to label %then [label %done]
then:
  call void asm sideeffect "; use $0", "s"(i32 %m)
  br label %done
done:
  ret void
}

; Not hoisted out of the loop (the default pipeline hoists it).
; CHECK-LABEL: {{^}}licm:
; CHECK: .LBB1_1:
; CHECK: s_mul_i32
; CHECK: s_cbranch_scc1 .LBB1_1
; DEFAULT-LABEL: {{^}}licm:
; DEFAULT: s_mul_i32
; DEFAULT: .LBB1_1:
; DEFAULT-NOT: s_mul_i32
; DEFAULT: s_cbranch_scc1 .LBB1_1
define amdgpu_kernel void @licm(i32 inreg %a, i32 inreg %b) #0 {
entry:
  br label %loop
loop:
  %i = phi i32 [0, %entry], [%i1, %loop]
  %inv = mul i32 %a, %b
  call void asm sideeffect "; use $0 $1", "s,s"(i32 %inv, i32 %i)
  %i1 = call i32 asm sideeffect "s_add_co_u32 $0, $1, 1", "=s,s"(i32 %i)
  callbr void asm sideeffect "s_cmp_lt_u32 $0, $1\0A\09s_cbranch_scc1 ${2:l}", "s,s,!i"(i32 %i1, i32 %a) to label %exit [label %loop]
exit:
  ret void
}

; The shared tail is not duplicated into %left (the default pipeline duplicates it).
; CHECK-LABEL: {{^}}taildup:
; CHECK: s_cbranch_scc1 [[RIGHT:.LBB[0-9_]+]]
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: ; %bb.1:
; CHECK-NEXT: ;;#ASMSTART
; CHECK-NEXT: ; left
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: s_branch [[TAIL:.LBB[0-9_]+]]
; CHECK-NEXT: [[RIGHT]]:
; CHECK: ; right
; CHECK: [[TAIL]]:
; CHECK: ; tail
; CHECK: s_endpgm
; CHECK-NOT: ; tail
; DEFAULT-LABEL: {{^}}taildup:
; DEFAULT: ; left
; DEFAULT: ; tail
; DEFAULT: ; right
; DEFAULT: ; tail
define amdgpu_kernel void @taildup(i32 inreg %a) #0 {
entry:
  callbr void asm sideeffect "s_cmp_eq_u32 $0, 0\0A\09s_cbranch_scc1 ${1:l}", "s,!i"(i32 %a) to label %left [label %right]
left:
  call void asm sideeffect "; left", ""()
  br label %tail
right:
  call void asm sideeffect "; right", ""()
  br label %tail
tail:
  call void asm sideeffect "; tail", ""()
  ret void
}

; The target's main-loop shape: a chain of beats, each with an exit branch,
; a fork at the end of the chain (exit or back to the head), and a re-entry
; block jumping into the middle of the chain (an irreducible cycle). The loop
; counter is an SSA value pinned to s71 by its constraints, so the joins need
; no copies. (By default FixIrreducible/UnifyLoopExits add guard blocks and
; vcc branches.)
; CHECK-LABEL: {{^}}irreducible:
; CHECK: s_mov_b32 s71, 0
; CHECK: s_cmp_eq_u32 s9, 0
; CHECK-NEXT: s_cbranch_scc0 [[REENTER:.LBB[0-9_]+]]
; CHECK: ; %bb.1: ; %fill
; CHECK: ; pipeline fill
; CHECK: s_branch [[S0:.LBB[0-9_]+]]
; CHECK-NEXT: [[REENTER]]:
; CHECK: ; re-entry
; CHECK: s_branch [[S1:.LBB[0-9_]+]]
; CHECK-NEXT: [[S0]]: ; %s0
; CHECK: ; beat 0
; CHECK: s_add_co_u32 s71, s71, 128
; CHECK: s_cmp_lt_i32 s71, s8
; CHECK: ; more beat 0
; CHECK: s_cbranch_scc0 [[EXIT0:.LBB[0-9_]+]]
; CHECK: [[S1]]: ; %s1
; CHECK-NOT: s_mov
; CHECK: ; beat 1
; CHECK: s_add_co_u32 s71, s71, 128
; CHECK: s_cmp_lt_i32 s71, s8
; CHECK: ; %bb.5: ; %fork
; CHECK: s_barrier_wait 0xfffd
; CHECK: s_cbranch_scc0 [[EXIT1:.LBB[0-9_]+]]
; CHECK-NEXT: ;;#ASMEND
; CHECK-NEXT: s_branch [[S0]]
; CHECK-NEXT: [[EXIT0]]:
; CHECK: ; exit slot 0
; CHECK: s_branch [[EPI:.LBB[0-9_]+]]
; CHECK-NEXT: [[EXIT1]]:
; CHECK: ; exit slot 1
; CHECK: ;;#ASMEND
; CHECK-NEXT: [[EPI]]: ; %epi
; CHECK: s_endpgm
; DEFAULT-LABEL: {{^}}irreducible:
; DEFAULT: irr.guard
; DEFAULT: s_cbranch_vccz
define amdgpu_kernel void @irreducible(i32 inreg %n, i32 inreg %re) #0 {
entry:
  %k.init = call i32 asm sideeffect "s_mov_b32 $0, 0", "={s71}"()
  callbr void asm sideeffect "s_cmp_eq_u32 $0, 0\0A\09s_cbranch_scc0 ${1:l}", "s,!i"(i32 %re) to label %fill [label %reenter]
fill:
  call void asm sideeffect "; pipeline fill", ""()
  br label %s0
reenter:
  call void asm sideeffect "; re-entry", ""()
  br label %s1
s0:
  %k.0 = phi i32 [%k.init, %fill], [%k.b, %fork]
  call void asm sideeffect "; beat 0", ""()
  %k.a = call i32 asm sideeffect "s_add_co_u32 $0, $1, 128", "={s71},{s71}"(i32 %k.0)
  call void asm sideeffect "s_cmp_lt_i32 $0, $1", "s,s,~{scc}"(i32 %k.a, i32 %n)
  call void asm sideeffect "; more beat 0", ""()
  callbr void asm sideeffect "s_cbranch_scc0 ${0:l}", "!i"() to label %s1 [label %exit0]
s1:
  %k.1 = phi i32 [%k.a, %s0], [%k.init, %reenter]
  call void asm sideeffect "; beat 1", ""()
  %k.b = call i32 asm sideeffect "s_add_co_u32 $0, $1, 128", "={s71},{s71}"(i32 %k.1)
  call void asm sideeffect "s_cmp_lt_i32 $0, $1", "s,s,~{scc}"(i32 %k.b, i32 %n)
  br label %fork
fork:
  call void asm sideeffect "s_barrier_wait 0xfffd", ""()
  callbr void asm sideeffect "s_cbranch_scc0 ${0:l}", "!i"() to label %s0 [label %exit1]
exit0:
  call void asm sideeffect "; exit slot 0", ""()
  br label %epi
exit1:
  call void asm sideeffect "; exit slot 1", ""()
  br label %epi
epi:
  call void asm sideeffect "; epilogue", ""()
  ret void
}

attributes #0 = { "amdgpu-exact-asm"="true" }
