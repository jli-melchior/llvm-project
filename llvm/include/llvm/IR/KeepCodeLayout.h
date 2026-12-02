//===- llvm/IR/KeepCodeLayout.h - "keep-code-layout" attribute --*- C++ -*-===//
//
// Part of the LLVM Project, under the Apache License v2.0 with LLVM Exceptions.
// See https://llvm.org/LICENSE.txt for license information.
// SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
//
//===----------------------------------------------------------------------===//
///
/// \file
/// The "keep-code-layout" function attribute asks codegen to keep the
/// function's CFG as written: blocks are emitted in IR order, branches are not
/// folded, duplicated, merged, if-converted or restructured, and instructions
/// are not hoisted or sunk into other blocks. Passes whose only job is such a
/// rewrite skip these functions; mandatory lowering still runs.
///
//===----------------------------------------------------------------------===//

#ifndef LLVM_IR_KEEPCODELAYOUT_H
#define LLVM_IR_KEEPCODELAYOUT_H

#include "llvm/ADT/StringRef.h"
#include "llvm/IR/Function.h"

namespace llvm {

inline constexpr StringLiteral KeepCodeLayoutAttr = "keep-code-layout";

inline bool keepsCodeLayout(const Function &F) {
  return F.hasFnAttribute(KeepCodeLayoutAttr);
}

} // namespace llvm

#endif // LLVM_IR_KEEPCODELAYOUT_H
