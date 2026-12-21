// SPDX-License-Identifier: GPL-3.0-or-later
// Included before every source. The lib runs where it was loaded and its GOT
// is never relocated, so all its symbols are reached relative to the PC.
#pragma GCC visibility push(hidden)
