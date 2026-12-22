# NDF — a bit-serial neural dataflow fabric (TinyTapeout, ttsky26c)

MAC cells on a self-routing banyan switch, with a small byte-phase processor beside
them sharing the same 24 pins. Six-by-two tiles.

**Each MAC cell is generated from a Lean model, `scellSeq`, whose signed accumulation
is proved in the Lean kernel** (github.com/jyh/saltworks at `52fe75d`,
`SaltWorks/HDL/MacBridge.lean`, `scellSeq_computes_signed_mac`). The combinational
core that model generates is proved equal to its arithmetic specification over all
inputs by SAT (saltworks'
`docs/ledger-tools/equiv_spec.sh`). **The shipped cell,
`src/mac_cell_signed_shell.v`, adds clear and enable gating and 64 state flops around
that core. The gating is proved on the Lean composition of the shell, `shCore` (saltworks'
`SaltWorks/HDL/ShellRun.lean`), not on that file, and no SAT run compares that file with a specification.** A separate SAT
miter checks that the whole tile's RTL at `01e19f7`, that file included, equals the
signed-off gate netlist (saltworks'
`SaltWorks/Silicon/Formal/refine_w5/run_w5.sh`).
The signed accumulation is proved for the drive schedule
the design specifies. **The sequencer that produces that schedule, the pin wrapper
and the fabric glue are agent-written RTL: neither proof of the cell covers them, and
the tile's miter compares them with the netlist, not with a specification.**

The datasheet is `docs/info.md`. The pin map, tile count and source list are in
`info.yaml`.

## Status: submitted to TTSKY26c

This design was submitted to the TinyTapeout TTSKY26c shuttle as project
`tt_um_saltworks_ndf_c32` (project 5500). The shuttle's repository,
[TinyTapeout/tinytapeout-sky-26c](https://github.com/TinyTapeout/tinytapeout-sky-26c),
took it from this repository's commit `01e19f7` in its commit `17b56199e6` on
2026-09-07, and the chip is made from that revision. The hardening run that
produced the submitted layout is this repository's Actions run 34058427540.

On 2026-11-13 the shuttle's copy of the datasheet gained an erratum for the RISC-V
core (TinyTapeout/tinytapeout-sky-26c#401, commit `30c4fad494`): SRA, SRAI and LW
do not conform on the fabricated core. The same erratum, with its causes and
software workarounds, is in [`docs/info.md`](docs/info.md).

`src/` is byte-identical to `01e19f7`. Later commits here change documentation,
comments and the repository's own checks, not the design.

## What is in this tree

| path | what |
|---|---|
| `src/` | the submitted RTL: the top module `tt_um_saltworks_ndf_c32` and the seven other files it is built from, listed in `info.yaml` under `source_files`. `mac_cell_signed_shell.v` and `ser_organ.v` are gate-level netlists emitted from Lean models, built from sky130 standard cells. |
| `test/` | the cocotb bench: `make` in `test/` runs it at RTL, and `make GATES=yes` against the post-layout gate-level netlist |
| `docs/info.md` | the datasheet, with the erratum |
| `info.yaml` | the TinyTapeout manifest: the pin map, the tile count and the source list |

The Lean models, their proofs and the generators that emit those two netlists are
in the SaltWorks repository, [github.com/jyh/saltworks](https://github.com/jyh/saltworks),
under `SaltWorks/HDL/` and `SaltWorks/Silicon/`.

`.devcontainer/`, `.vscode/`, `LICENSE` and the workflows other than `scrub.yml` come
from TinyTapeout's template repository. `scrub.yml`, `scripts/` and `.githooks/` are
this repository's own publication checks, added after submission.
