//===- AMDGPUExactRegion.h - Exact region membership ------------*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
//
/// \file
/// An exact region is the code executed between llvm.amdgcn.exact.region.begin
/// and llvm.amdgcn.exact.region.end (EXACT_REGION_BEGIN / EXACT_REGION_END after
/// selection). It may span several blocks, e.g. a loop with its back-edge:
/// begin goes in the preheader, end in every exit block. Membership is a
/// forward dataflow over the CFG: the function entry is outside, begin enters,
/// end leaves. Every block must be reached either only from inside or only from
/// outside a region; anything else is diagnosed as malformed.
///
/// Inside a region the late passes leave the author's instruction stream alone
/// (no waits, hazard nops, s_delay_alu, s_clause, s_set_vgpr_msb, VOPD, no
/// reordering). The markers themselves are not part of the region.
//
//===----------------------------------------------------------------------===//

#ifndef LLVM_LIB_TARGET_AMDGPU_AMDGPUEXACTREGION_H
#define LLVM_LIB_TARGET_AMDGPU_AMDGPUEXACTREGION_H

#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/DenseSet.h"
#include "llvm/ADT/SmallPtrSet.h"

namespace llvm {

class BasicBlock;
class Function;
class MachineBasicBlock;
class MachineFunction;
class MachineInstr;

namespace AMDGPU {

bool isExactRegionBegin(const MachineInstr &MI);
bool isExactRegionEnd(const MachineInstr &MI);
inline bool isExactRegionMarker(const MachineInstr &MI) {
  return isExactRegionBegin(MI) || isExactRegionEnd(MI);
}

/// Flags of llvm.amdgcn.exact.region.begin.
///  bits [9:0]: counters to flush (wait to 0) before the region, one bit per
///    AMDGPU::InstCounterType: 0 loadcnt/vmcnt, 1 dscnt, 2 expcnt,
///    3 storecnt/vscnt, 4 samplecnt, 5 bvhcnt, 6 kmcnt, 7 xcnt, 8 asynccnt,
///    9 tensorcnt. A counter that is not flushed is inherited: the author's
///    waits inside the region are responsible for what is still outstanding.
///  bit 16: do not resolve hazards against code before the region (no
///    s_wait_alu / nop padding before begin).
enum : unsigned {
  ExactRegionFlushAll = 0x3ff,
  /// Everything except dscnt and tensorcnt: a software-pipelined main loop
  /// usually consumes LDS fills and TDM loads issued by its prologue.
  ExactRegionFlushDefault = ExactRegionFlushAll & ~((1u << 1) | (1u << 9)),
  ExactRegionNoEntryHazards = 1u << 16,
};

/// Counters (bit per AMDGPU::InstCounterType) to flush before \p Begin; the
/// marker's flags unless -amdgpu-exact-region-flush=<mask> overrides them.
unsigned exactRegionFlushMask(const MachineInstr &Begin);

/// \returns true if hazards between code before \p Begin and the first
/// instructions of the region are to be resolved before \p Begin.
bool exactRegionResolvesEntryHazards(const MachineInstr &Begin);

/// Region membership of a machine function, computed from the markers.
class ExactRegionInfo {
public:
  ExactRegionInfo() = default;
  /// If \p Diagnose, report malformed regions as errors.
  explicit ExactRegionInfo(const MachineFunction &MF, bool Diagnose = false) {
    compute(MF, Diagnose);
  }

  void compute(const MachineFunction &MF, bool Diagnose = false);

  /// \returns true if the function has no region markers.
  bool empty() const { return !HasMarkers; }

  /// \returns true if \p MI was inside a region when this was computed.
  bool contains(const MachineInstr &MI) const { return Instrs.contains(&MI); }

  /// Membership by walking back to the nearest marker in \p MI's block; also
  /// correct for instructions created after compute() as long as the CFG and
  /// the markers did not change.
  bool isInRegion(const MachineInstr &MI) const;

  bool isInRegionAtEntry(const MachineBasicBlock &MBB) const;
  bool isInRegionAtExit(const MachineBasicBlock &MBB) const;

  /// \returns true if any point of \p MBB is inside a region or \p MBB holds
  /// a marker.
  bool touches(const MachineBasicBlock &MBB) const {
    return Touching.contains(&MBB);
  }

private:
  bool HasMarkers = false;
  DenseMap<const MachineBasicBlock *, std::pair<bool, bool>> EntryExit;
  SmallPtrSet<const MachineBasicBlock *, 16> Touching;
  SmallPtrSet<const MachineBasicBlock *, 16> MarkerBlocks;
  DenseSet<const MachineInstr *> Instrs;
};

/// IR level: collect the blocks of \p F that hold a region marker or start
/// inside a region. \returns false if \p F has no markers.
bool collectExactRegionBlocks(const Function &F,
                              SmallPtrSetImpl<const BasicBlock *> &Blocks);

/// \returns true if \p F calls llvm.amdgcn.exact.region.begin.
bool hasExactRegions(const Function &F);

} // namespace AMDGPU
} // namespace llvm

#endif // LLVM_LIB_TARGET_AMDGPU_AMDGPUEXACTREGION_H
