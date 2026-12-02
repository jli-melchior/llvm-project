//===- AMDGPUExactRegion.cpp - Exact region membership --------------------===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//

#include "AMDGPUExactRegion.h"
#include "AMDGPU.h"
#include "MCTargetDesc/AMDGPUMCTargetDesc.h"
#include "llvm/ADT/PostOrderIterator.h"
#include "SIInstrInfo.h"
#include "SIMachineFunctionInfo.h"
#include "llvm/CodeGen/MachineFunction.h"
#include "llvm/CodeGen/MachineFunctionPass.h"
#include "llvm/IR/CFG.h"
#include "llvm/IR/DiagnosticInfo.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/Instructions.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/IR/IntrinsicsAMDGPU.h"
#include "llvm/Support/CommandLine.h"

using namespace llvm;

static cl::opt<int> ExactRegionFlush(
    "amdgpu-exact-region-flush", cl::Hidden, cl::init(-1),
    cl::desc("Counters to wait for before every exact region (bit per "
             "counter: 0 load, 1 ds, 2 exp, 3 store, 4 sample, 5 bvh, 6 km, "
             "7 x, 8 async, 9 tensor); -1 uses each marker's flags"));

static cl::opt<bool> ExactRegionNoEntryHazardsOpt(
    "amdgpu-exact-region-no-entry-hazards", cl::Hidden, cl::init(false),
    cl::desc("Do not resolve hazards against code before exact regions"));

bool AMDGPU::isExactRegionBegin(const MachineInstr &MI) {
  return MI.getOpcode() == AMDGPU::EXACT_REGION_BEGIN;
}

bool AMDGPU::isExactRegionEnd(const MachineInstr &MI) {
  return MI.getOpcode() == AMDGPU::EXACT_REGION_END;
}

unsigned AMDGPU::exactRegionFlushMask(const MachineInstr &Begin) {
  if (ExactRegionFlush >= 0)
    return ExactRegionFlush & ExactRegionFlushAll;
  return Begin.getOperand(0).getImm() & ExactRegionFlushAll;
}

bool AMDGPU::exactRegionResolvesEntryHazards(const MachineInstr &Begin) {
  return !ExactRegionNoEntryHazardsOpt &&
         !(Begin.getOperand(0).getImm() & ExactRegionNoEntryHazards);
}

namespace {
/// Region state at a program point. Unknown: not reached yet.
enum class RState : uint8_t { Unknown, Out, In, Conflict };

RState meet(RState A, RState B) {
  if (A == RState::Unknown)
    return B;
  if (B == RState::Unknown || A == B)
    return A;
  return RState::Conflict;
}
} // namespace

void AMDGPU::ExactRegionInfo::compute(const MachineFunction &MF,
                                      bool Diagnose) {
  HasMarkers = false;
  EntryExit.clear();
  Touching.clear();
  MarkerBlocks.clear();
  Instrs.clear();

  for (const MachineBasicBlock &MBB : MF)
    for (const MachineInstr &MI : MBB.instrs())
      if (isExactRegionMarker(MI)) {
        HasMarkers = true;
        MarkerBlocks.insert(&MBB);
        break;
      }
  if (!HasMarkers)
    return;

  const Function &F = MF.getFunction();
  auto Error = [&](const MachineInstr *MI, const MachineBasicBlock &MBB,
                   const Twine &Msg) {
    if (!Diagnose)
      return;
    F.getContext().diagnose(DiagnosticInfoUnsupported(
        F, "exact region: " + Msg + " in bb." + Twine(MBB.getNumber()),
        MI ? MI->getDebugLoc() : DebugLoc()));
  };

  // Forward dataflow over the CFG to a fixed point.
  DenseMap<const MachineBasicBlock *, RState> In, Out;
  ReversePostOrderTraversal<const MachineFunction *> RPOT(&MF);
  auto Transfer = [](const MachineBasicBlock &MBB, RState S) {
    if (S == RState::Conflict)
      S = RState::Out;
    for (const MachineInstr &MI : MBB.instrs()) {
      if (isExactRegionBegin(MI))
        S = RState::In;
      else if (isExactRegionEnd(MI))
        S = RState::Out;
    }
    return S;
  };
  for (bool Changed = true; Changed;) {
    Changed = false;
    for (const MachineBasicBlock *MBB : RPOT) {
      RState S = MBB == &MF.front() ? RState::Out : RState::Unknown;
      for (const MachineBasicBlock *P : MBB->predecessors())
        S = meet(S, Out.lookup(P));
      In[MBB] = S;
      RState O = Transfer(*MBB, S);
      if (Out.lookup(MBB) != O) {
        Out[MBB] = O;
        Changed = true;
      }
    }
  }

  for (const MachineBasicBlock &MBB : MF) {
    RState S = In.lookup(&MBB);
    if (S == RState::Conflict)
      Error(nullptr, MBB,
            "block is reached both from inside and from outside a region "
            "(begin must dominate the region and end must be on every exit)");
    bool InRegion = S == RState::In;
    bool EntryIn = InRegion;
    bool Touch = InRegion || MarkerBlocks.contains(&MBB);
    for (const MachineInstr &MI : MBB.instrs()) {
      if (isExactRegionBegin(MI)) {
        if (InRegion)
          Error(&MI, MBB, "nested exact.region.begin");
        InRegion = true;
        continue;
      }
      if (isExactRegionEnd(MI)) {
        if (!InRegion)
          Error(&MI, MBB, "exact.region.end outside a region");
        InRegion = false;
        continue;
      }
      if (InRegion)
        Instrs.insert(&MI);
    }
    if (Touch)
      Touching.insert(&MBB);
    EntryExit[&MBB] = {EntryIn, InRegion};
  }
}

bool AMDGPU::ExactRegionInfo::isInRegionAtEntry(
    const MachineBasicBlock &MBB) const {
  auto It = EntryExit.find(&MBB);
  return It != EntryExit.end() && It->second.first;
}

bool AMDGPU::ExactRegionInfo::isInRegionAtExit(
    const MachineBasicBlock &MBB) const {
  auto It = EntryExit.find(&MBB);
  return It != EntryExit.end() && It->second.second;
}

bool AMDGPU::ExactRegionInfo::isInRegion(const MachineInstr &MI) const {
  if (!HasMarkers || isExactRegionMarker(MI))
    return false;
  const MachineBasicBlock &MBB = *MI.getParent();
  if (MarkerBlocks.contains(&MBB)) {
    for (auto It = MachineBasicBlock::const_instr_iterator(MI.getIterator()),
              B = MBB.instr_begin();
         It != B;) {
      --It;
      if (isExactRegionBegin(*It))
        return true;
      if (isExactRegionEnd(*It))
        return false;
    }
  }
  return isInRegionAtEntry(MBB);
}

static bool isIRMarker(const Instruction &I, Intrinsic::ID ID) {
  const auto *II = dyn_cast<IntrinsicInst>(&I);
  return II && II->getIntrinsicID() == ID;
}

bool AMDGPU::hasExactRegions(const Function &F) {
  for (const BasicBlock &BB : F)
    for (const Instruction &I : BB)
      if (isIRMarker(I, Intrinsic::amdgcn_exact_region_begin))
        return true;
  return false;
}

bool AMDGPU::collectExactRegionBlocks(
    const Function &F, SmallPtrSetImpl<const BasicBlock *> &Blocks) {
  SmallPtrSet<const BasicBlock *, 8> Markers;
  for (const BasicBlock &BB : F)
    for (const Instruction &I : BB)
      if (isIRMarker(I, Intrinsic::amdgcn_exact_region_begin) ||
          isIRMarker(I, Intrinsic::amdgcn_exact_region_end))
        Markers.insert(&BB);
  if (Markers.empty())
    return false;

  DenseMap<const BasicBlock *, RState> In, Out;
  ReversePostOrderTraversal<const Function *> RPOT(&F);
  for (bool Changed = true; Changed;) {
    Changed = false;
    for (const BasicBlock *BB : RPOT) {
      RState S = BB->isEntryBlock() ? RState::Out : RState::Unknown;
      for (const BasicBlock *P : predecessors(BB))
        S = meet(S, Out.lookup(P));
      In[BB] = S;
      if (S == RState::Conflict)
        S = RState::Out;
      if (Markers.contains(BB))
        for (const Instruction &I : *BB) {
          if (isIRMarker(I, Intrinsic::amdgcn_exact_region_begin))
            S = RState::In;
          else if (isIRMarker(I, Intrinsic::amdgcn_exact_region_end))
            S = RState::Out;
        }
      if (Out.lookup(BB) != S) {
        Out[BB] = S;
        Changed = true;
      }
    }
  }
  for (const BasicBlock &BB : F)
    if (Markers.contains(&BB) || In.lookup(&BB) == RState::In ||
        In.lookup(&BB) == RState::Conflict)
      Blocks.insert(&BB);
  return true;
}

//===----------------------------------------------------------------------===//
// Pre-RA preparation and post-RA check.
//===----------------------------------------------------------------------===//

enum class RegionDiagKind { None, Warning, Error };
static cl::opt<RegionDiagKind> ExactRegionDiag(
    "amdgpu-exact-region-diag", cl::Hidden,
    cl::desc("Diagnose copies, spills, reloads and rematerialized "
             "instructions the register allocator put inside exact regions"),
    cl::init(RegionDiagKind::Error),
    cl::values(clEnumValN(RegionDiagKind::None, "none", "no diagnostic"),
               clEnumValN(RegionDiagKind::Warning, "warning", "warning"),
               clEnumValN(RegionDiagKind::Error, "error", "error")));

namespace {

/// Runs after PHI elimination (at the end of the pre-RA pipeline):
///  - The tail of the block holding a begin marker whose region continues
///    into the successors is block-exit glue made by the compiler (PHI copies,
///    constants for the loop's PHIs). Move it in front of the marker so it is
///    ordinary code, not part of the region.
///  - Record the region's instructions for AMDGPUExactRegionCheck.
class AMDGPUExactRegionPrepare : public MachineFunctionPass {
public:
  static char ID;
  AMDGPUExactRegionPrepare() : MachineFunctionPass(ID) {}
  StringRef getPassName() const override {
    return "AMDGPU exact region prepare";
  }
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.setPreservesAll();
    MachineFunctionPass::getAnalysisUsage(AU);
  }
  bool runOnMachineFunction(MachineFunction &MF) override;
};

/// Runs right after register allocation: move split copies on the region's
/// entry edge in front of the begin marker, then report anything else the
/// allocator put inside a region (copies, spills, reloads, rematerialized
/// defs).
class AMDGPUExactRegionCheck : public MachineFunctionPass {
public:
  static char ID;
  AMDGPUExactRegionCheck() : MachineFunctionPass(ID) {}
  StringRef getPassName() const override { return "AMDGPU exact region check"; }
  void getAnalysisUsage(AnalysisUsage &AU) const override {
    AU.setPreservesCFG();
    MachineFunctionPass::getAnalysisUsage(AU);
  }
  bool runOnMachineFunction(MachineFunction &MF) override;
};

} // namespace

bool AMDGPUExactRegionPrepare::runOnMachineFunction(MachineFunction &MF) {
  SIMachineFunctionInfo *MFI = MF.getInfo<SIMachineFunctionInfo>();
  MFI->ExactRegionPreRAInstrs.reset();
  if (AMDGPU::isExactAsmFunction(MF.getFunction()))
    return false;
  AMDGPU::ExactRegionInfo Regions(MF);
  if (Regions.empty())
    return false;

  bool Changed = false;
  for (MachineBasicBlock &MBB : MF) {
    if (!Regions.isInRegionAtExit(MBB))
      continue;
    // Find the last marker; it must be a begin (the region continues).
    MachineInstr *Begin = nullptr;
    for (MachineInstr &MI : MBB.instrs())
      if (AMDGPU::isExactRegionMarker(MI))
        Begin = &MI;
    if (!Begin || !AMDGPU::isExactRegionBegin(*Begin))
      continue;
    MachineBasicBlock::iterator Term = MBB.getFirstTerminator();
    for (MachineBasicBlock::iterator I = std::next(Begin->getIterator());
         I != Term;) {
      MachineInstr &MI = *I++;
      MI.removeFromParent();
      MBB.insert(Begin->getIterator(), &MI);
      Changed = true;
    }
  }

  auto Set = std::make_shared<DenseSet<const MachineInstr *>>();
  AMDGPU::ExactRegionInfo After(MF);
  for (const MachineBasicBlock &MBB : MF)
    for (const MachineInstr &MI : MBB.instrs())
      if (After.contains(MI))
        Set->insert(&MI);
  MFI->ExactRegionPreRAInstrs = std::move(Set);
  MFI->invalidateExactRegions();
  return Changed;
}

bool AMDGPUExactRegionCheck::runOnMachineFunction(MachineFunction &MF) {
  SIMachineFunctionInfo *MFI = MF.getInfo<SIMachineFunctionInfo>();
  MFI->invalidateExactRegions();
  auto Recorded = std::move(MFI->ExactRegionPreRAInstrs);
  if (!Recorded)
    return false;
  // Live-range split copies the allocator put on a region's entry or exit edge
  // belong outside: between a begin marker and the end of its block (and at
  // the top of a sole successor block) they move in front of the marker, like
  // the PHI glue AMDGPUExactRegionPrepare moves before RA; in front of an end
  // marker (and in a pure-copy sole predecessor block) they move after it.
  bool Changed = false;
  auto IsSplitCopy = [&](const MachineInstr &MI) {
    return MI.isCopy() && !Recorded->contains(&MI);
  };
  auto MoveCopies = [&](MachineBasicBlock::iterator From,
                        MachineBasicBlock::iterator To,
                        MachineBasicBlock &Dst,
                        MachineBasicBlock::iterator Where) {
    for (MachineBasicBlock::iterator I = From; I != To;) {
      MachineInstr &MI = *I++;
      if (!IsSplitCopy(MI))
        break;
      MI.removeFromParent();
      Dst.insert(Where, &MI);
      Changed = true;
    }
  };
  for (MachineBasicBlock &MBB : MF) {
    for (MachineInstr &M : make_early_inc_range(MBB)) {
      MachineBasicBlock::iterator MIt(M);
      if (AMDGPU::isExactRegionBegin(M)) {
        MoveCopies(std::next(MIt), MBB.getFirstTerminator(), MBB, MIt);
        if (MBB.getFirstTerminator() == std::next(MIt) &&
            MBB.succ_size() == 1 && (*MBB.succ_begin())->pred_size() == 1) {
          MachineBasicBlock &S = **MBB.succ_begin();
          MoveCopies(S.begin(), S.getFirstTerminator(), MBB, MIt);
        }
      } else if (AMDGPU::isExactRegionEnd(M)) {
        MachineBasicBlock::iterator After = std::next(MIt);
        // Copies in front of the marker, then a pure-copy sole predecessor.
        if (std::all_of(MBB.begin(), MIt,
                        [&](const MachineInstr &MI) { return IsSplitCopy(MI); }))
          MoveCopies(MBB.begin(), MIt, MBB, After);
        if (MBB.pred_size() == 1 && MBB.begin() == MIt) {
          MachineBasicBlock &P = **MBB.pred_begin();
          MachineBasicBlock::iterator PT = P.getFirstTerminator();
          bool PureCopies =
              P.succ_size() == 1 &&
              std::all_of(P.begin(), PT,
                          [&](const MachineInstr &MI) { return IsSplitCopy(MI); }) &&
              std::all_of(PT, P.end(), [](const MachineInstr &MI) {
                return MI.isUnconditionalBranch();
              });
          if (PureCopies)
            MoveCopies(P.begin(), PT, MBB, After);
        }
      }
    }
  }
  if (ExactRegionDiag == RegionDiagKind::None)
    return Changed;
  AMDGPU::ExactRegionInfo Regions(MF);
  const SIInstrInfo *TII = MF.getSubtarget<GCNSubtarget>().getInstrInfo();
  const Function &F = MF.getFunction();
  for (const MachineBasicBlock &MBB : MF)
    for (const MachineInstr &MI : MBB.instrs()) {
      if (!Regions.contains(MI) || MI.isMetaInstruction())
        continue;
      const char *What = nullptr;
      if (MI.isCopy()) {
        // A copy between register banks (e.g. an SGPR value used as a VGPR
        // operand) is a real v_mov the IR asked for. A copy within a bank is
        // the allocator's (live range split, uncoalesced PHI or tied operand).
        const SIRegisterInfo &TRI = TII->getRegisterInfo();
        const MachineRegisterInfo &MRI = MF.getRegInfo();
        Register Dst = MI.getOperand(0).getReg(), Src = MI.getOperand(1).getReg();
        if (TRI.isSGPRReg(MRI, Dst) == TRI.isSGPRReg(MRI, Src) ||
            !Recorded->contains(&MI))
          What = "register allocator copy";
      } else if (TII->isSpill(MI))
        What = "spill or reload";
      else if (!Recorded->contains(&MI))
        What = "compiler-generated instruction (rematerialized def?)";
      if (!What)
        continue;
      std::string Str;
      raw_string_ostream OS(Str);
      MI.print(OS, /*IsStandalone=*/true, /*SkipOpers=*/false,
               /*SkipDebugLoc=*/true, /*AddNewLine=*/false);
      F.getContext().diagnose(DiagnosticInfoUnsupported(
          F, Twine("exact region: ") + What + " inside the region: " + OS.str(),
          MI.getDebugLoc(),
          ExactRegionDiag == RegionDiagKind::Error ? DS_Error : DS_Warning));
    }
  return Changed;
}

char AMDGPUExactRegionPrepare::ID = 0;
char &llvm::AMDGPUExactRegionPrepareID = AMDGPUExactRegionPrepare::ID;
INITIALIZE_PASS(AMDGPUExactRegionPrepare, "amdgpu-exact-region-prepare",
                "AMDGPU exact region prepare", false, false)

char AMDGPUExactRegionCheck::ID = 0;
char &llvm::AMDGPUExactRegionCheckID = AMDGPUExactRegionCheck::ID;
INITIALIZE_PASS(AMDGPUExactRegionCheck, "amdgpu-exact-region-check",
                "AMDGPU exact region check", false, false)
