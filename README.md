# NDF — a bit-serial neural dataflow fabric (TinyTapeout, ttsky26c)

MAC cells on a self-routing banyan switch, with a small 32-bit RISC-V core (a subset of
RV32I) beside them that reaches its memory one byte at a time, sharing the same 24 pins.
Six-by-two tiles.

**Each MAC cell is generated from a Lean model, `scellSeq`, whose signed accumulation
is proved in the Lean kernel** (github.com/jyh/saltworks at `52fe75d`,
`SaltWorks/HDL/MacBridge.lean`, `scellSeq_computes_signed_mac`). The combinational
core that model generates is proved equal to its arithmetic specification over all
inputs by SAT (saltworks'
`docs/ledger-tools/equiv_spec.sh`). **The shipped cell,
`src/mac_cell_signed_shell.v`, adds clear and enable gating and 64 state flops around
that core. The gating is proved, for a single clock cycle, on the Lean composition of the
shell, `shCore` (saltworks'
`SaltWorks/HDL/ShellRun.lean`), not on that file, and no SAT run compares that file with a specification.** A separate SAT
miter checks that the whole tile's RTL at `01e19f7`, that file included, equals the
signed-off gate netlist (saltworks'
`SaltWorks/Silicon/Formal/refine_w5/run_w5.sh`).
The accumulation theorem covers one product: the weight starts in its register, the input
bits stream in, the last cycle subtracts for the sign, and neither the shifted weight nor
any sum overflows 32 bits. It does not cover the loading of a weight, and on the
submitted design the loading is wrong: see the second erratum below. **The sequencer
that drives the cells, the pin wrapper and the fabric glue are agent-written RTL: neither
proof of the cell covers them, and the tile's miter compares them with the netlist, not
with a specification.** The RISC-V core was not verified before submission. Since
2026-10-06 a Lean theorem, `core32bus_refinesE`, describes a model of the core with its
three defects, listed below, written in; the datasheet's addendum gives its scope.

The datasheet is `docs/info.md`. The pin map, tile count and source list are in
`info.yaml`.

## Status: submitted to TTSKY26c

This design was submitted to the TinyTapeout TTSKY26c shuttle as project
`tt_um_saltworks_ndf_c32` (project 5500). The shuttle's repository,
[TinyTapeout/tinytapeout-sky-26c](https://github.com/TinyTapeout/tinytapeout-sky-26c),
took it from this repository's commit `01e19f7` in its commit `17b56199e6` on
2026-09-07, and that is the revision submitted for fabrication. The hardening run that
produced the submitted layout is this repository's Actions run 34058427540.

The shuttle has not delivered chips yet.
[TinyTapeout's page](https://tinytapeout.com/chips/), read on 2026-12-22, expects them on
2027-03-11. Nothing in this repository was measured on a chip.

On 2026-11-13 the shuttle's copy of the datasheet gained an erratum for the RISC-V
core (TinyTapeout/tinytapeout-sky-26c#401, commit `30c4fad494`): SRA, SRAI and LW
do not conform on the submitted core. The erratum, with its causes and
software workarounds, is in [`docs/info.md`](docs/info.md). It was corrected there on
2026-12-23: no store to the loaded address may stand between the two `LW`s of the
workaround, nor an instruction that writes `rs1` or reads `rd`, and no jump may
enter between them or at the second. The shuttle's copy does not have the correction yet.

A second erratum, of 2026-12-23, concerns the MAC cells. Of the 256 int8 weights, 0 and −1 load as sent and the
others do not, and a result frame carries bits 6 to 13 of the accumulator, not its low byte. So the submitted
design does not compute the 2-2-1 network that its timetable was built for. It can still test the sign of a
weighted sum. This was found after submission, in simulation, and it is the same on the submitted RTL and on the
signed-off netlist. The causes, and what a host can use, are in [`docs/info.md`](docs/info.md). The shuttle's copy of
the datasheet does not have this erratum yet.

The processor has a limit that is not a fault of an instruction. It takes each byte of a word in the cycle in which it
shows the same byte of the address. So the first byte is due when only the low eight address bits are out, enough to tell 256 bytes of program apart,
and 256 bytes of data to load. With one `sof` pulse in each fetch and load a host can serve 16 MiB, and the neural half does
not finish a run meanwhile. See "How much memory a host can serve" in [`docs/info.md`](docs/info.md). The shuttle's copy of the datasheet
does not say this yet.

`src/` is byte-identical to `01e19f7`. Later commits here change documentation,
comments and the repository's own checks, not the design.

## What is in this tree

| path | what |
|---|---|
| `src/` | the submitted RTL: the top module `tt_um_saltworks_ndf_c32` and the seven other files it is built from, listed in `info.yaml` under `source_files`. `mac_cell_signed_shell.v` and `ser_organ.v` are gate-level netlists emitted from Lean models, built from sky130 standard cells. `slicea16bma.v` and `tt_um_saltworks_ndf.v` are an earlier core and an earlier top module, and are not in the submitted design. |
| `test/` | the cocotb bench: `make` in `test/` runs it at RTL, and `make GATES=yes` against the post-layout gate-level netlist; that second run needs the netlist and the sky130 PDK ([`test/README.md`](test/README.md)) |
| `docs/info.md` | the datasheet, with the two errata |
| `info.yaml` | the TinyTapeout manifest: the pin map, the tile count and the source list |

The Lean models, their proofs and the generators that emit those two netlists are
in the SaltWorks repository, [github.com/jyh/saltworks](https://github.com/jyh/saltworks),
under `SaltWorks/HDL/` and `SaltWorks/Silicon/`. The proofs about `ser_organ` are about its
structure; none states what it sends.

`.devcontainer/`, `.vscode/`, `LICENSE`, `test/tb.gtkw` and the workflows other than `scrub.yml` come
from TinyTapeout's template repository as they are. `info.yaml`, `src/config.json`, `docs/info.md` and the
other files of `test/`, except `sky130_models.v`, began as files of that template. `scrub.yml`, `scripts/` and
`.githooks/` are this repository's own publication checks, added after submission.

## Made with

Claude models of Anthropic, working as agents under Jason Hickey's direction, wrote the RTL, the test bench and
the documents, and, in SaltWorks, the Lean models and the generators behind the two emitted netlists. That no RTL
was written by a human rests on the author's word: some of the commits do not name their writer.

The submitted layout was made by TinyTapeout's GitHub action,
[tt-gds-action](https://github.com/TinyTapeout/tt-gds-action), with
[LibreLane](https://github.com/librelane/librelane) 3.0.5, which ran Yosys for synthesis, OpenROAD for
placement and routing, and Magic to write the layout file. The outline of the tile and the places of its pins come
from TinyTapeout's template. The process is SkyWater's open 130 nm process, sky130A, as
[open_pdks](https://github.com/fossi-foundation/open-pdks) packages it (version `8afc8346a57f`). The bench runs on
cocotb and Icarus Verilog.
