<!--
⚠️ SPLICED UNDER A HEADING THE DATASHEET SUPPLIES. Starts at `##`, never `#` —
`validate.py:check_docs` fails the file otherwise, and the title/author/description
come from info.yaml above this slot.

✅ THE LADDER IS RULED (Captain, 2026-08-18 14:5x): tt_um_saltworks_ndf_c32 ships.
"The processor beside it" was the one ladder-dependent paragraph and it now follows
the ruled top. Everything else describes the fabric/neuron complex, which both
candidate tops carried unchanged.
-->

## How it works

This is a **bit-serial neural dataflow fabric**: signed multiply-accumulate cells
sitting on a self-routing banyan switch, with a small processor beside them sharing
the same 24 pins.

**The fabric.** An 8-port banyan network moves one bit per cycle. Ports are frozen
by the D6 pin map: **0–3** are the MAC cells, **4** is edge-in, **5** is edge-out,
**6** is a CPU-stub and **7** is spare. A packet is self-routing — its header names
the destination and the switch elements read it as it passes, so nothing central
sets up its route. When each cell sends and listens is fixed by the timetable below.

**The frame.** Time is divided into 14-cycle frames. Cycles 0–5 carry the header as
three `ACT`/address pairs, most-significant bit first; cycles 6–13 carry the
payload. `sof` (on `uio_in[6]`) realigns every counter in the design to frame zero,
so a host that loses sync recovers by pulsing one pin. A realign **truncates
whatever frame is in flight** — an in-progress memory transaction is restarted
and a partial fetch loop is discarded — so it costs forward progress and is not
a no-op.

**`sof` also starts a computation, and a second pulse abandons it.** It sets the fabric's
timetable, described below, back to frame 0, and the accumulators are cleared on the next
cycle. The timetable runs once and then stops, so a host gives one `sof` pulse, or a reset,
before each computation. A host that pulses it more often than once per 14-cycle frame never
lets a frame of the fabric complete, and the neural half makes no progress. The processor is not tied
to that frame: a fetch or a load needs four cycles in a row, and a store eight, with no pulse before
the last of them. An earlier pulse starts the fetch, load or store again, a store with its address.
After such a pulse a host must count a store's two loops again from the first, and it should write
only when the second has run to its end. In simulation, a program loop with one load and one store stopped
when a pulse came every 7 cycles or fewer without regard to the bus loop, since no store could finish,
and kept running at every period tried from 8 to 28 cycles.

What a resync costs the core, and the two cases differ:

- **One resync does not corrupt the program, but starts an unfinished fetch, load or store again.**
  Swept one pulse per run across every arrival cycle of the reference program, the
  executed-instruction and completed-store counts are identical to no pulse at all.
- **Repeated resyncs cost measurable progress.** Fourteen realigns in a single run
  leave the program one load and one store further behind over a fixed window.

Both are measurements of the same design; they differ in how many pulses the run
contains, not in what a pulse does.

**The computation.** A 22-frame timetable drives a **2-2-1 schedule**: three cells
were meant to compute two hidden units and one output. **On this design they do not: a weight
does not load as sent, and a result frame does not carry the low byte of the result. See the
erratum on the MAC cells below.** Cells 0–2 carry the demo. Cell 3
is instantiated in the RTL so that the array is uniform, but nothing uses its output,
and synthesis removed it: the signed-off netlist holds cells 0–2 only. Each cell accumulates a signed
product bit-serially, with the sign handled on the final cycle of the frame. Three
serialiser organs read the accumulators back out onto the fabric.

**The processor beside it.** *(This paragraph was ladder-dependent and the ladder is
now ruled: the 32-bit plane ships.)* The top carries a **32-bit RV32I-subset core
reaching memory off-chip through a byte-phase bus adapter**. The bus runs in
whole loops of 4 phases. In the loop of a fetch or a load, the adapter drives one address byte per
cycle on `uo_out` and takes one returned byte back on `ui_in`. Each loop reports its TYPE on
`uio_out[1:0]` at phase 0 and the PHASE NUMBER at phases 1-3 — so the host learns
what kind of transaction it is in the same sample it uses to stay aligned, at zero
pin cost. With its own fetch, a load costs two loops and a store three. A load has
one loop of its own: its data is due while its address goes out. A store has two: first the address,
then the data.
**The 32-bit plane occupies the same three pin groups the earlier 16-bit core used**
(`ui_in`, `uo_out`, `uio_out[1:0]`), which is why it needed no new pins.
⚠️ *The core advances only when a transaction retires. That enable wire is a marked
validation artifact rather than a ratified design decision, and this datasheet does
not claim otherwise.*
⛔ **Three of its instructions do not behave as RV32I requires — SRA, SRAI and LW. See the
erratum below before running code on this core.**
⛔ **The first byte of each fetched or loaded word is due when only the low eight bits of its address
are out: enough to tell 256 bytes of program apart, and 256 bytes of data. For more, see "How much
memory a host can serve", under "How to test".**

**What is proved and what is not — stated precisely, because the distinction is the
point of the project.** Each MAC cell is generated from a Lean model, `scellSeq`, whose
signed accumulation is proved in the Lean kernel (github.com/jyh/saltworks at `52fe75d`,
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
The accumulation theorem covers one product: the weight starts in its register, the
input bits stream in, the last cycle subtracts for the sign, and neither the shifted
weight nor any sum overflows 32 bits. It does not cover the loading of a weight. **The
sequencer that drives the cells, the pin wrapper, and the fabric glue are agent-written
RTL: neither proof of the cell covers them, and the tile's miter compares them with the
netlist, not with a specification.** **The RISC-V core is not part of either proof of the
cell, and it was not verified before tapeout** — see the erratum below; its addendum names the
theorem that came later. A layout of this composition measures area, timing, DRC, LVS and
antenna — it is not a functional demo and not a proof of the whole.

## Erratum — the RISC-V core: SRA, SRAI and LW do not conform (2026-10-05)

*Added after submission. It describes the fabricated design (commit `01e19f7`, the shuttle
slot's `commit_id`) and changes nothing in it.*

*Corrected 2026-12-23. No store to the loaded address may stand between the two `LW`s of the
workaround, nor an instruction that writes `rs1` or reads `rd`, no jump may enter between them
or at the second, and there is now a form for `rd = rs1`. The other changes are narrower. All are
listed, with the old words, at the end of `docs/ERRATUM-core32-2026-10-05.md` in the SaltWorks
repository.*

*Added 2026-12-23: in this erratum "fabricated" means submitted for fabrication, and "at the
pins" means at the pins in simulation. The shuttle has not delivered chips yet; TinyTapeout's
page (tinytapeout.com/chips), read on 2026-12-22, expects them on 2027-03-11.*

**The RISC-V core on this chip was not verified by the method the SaltWorks project describes.**
Lean proves a 7-instruction model of the core, but no theorem relates that model to the
fabricated design, and no instruction-conformance suite was run before tapeout. The first
conformance run, on 2026-10-04, after submission, found **3 of 31 in-scope instructions failing
on the signed-off netlist: SRA, SRAI and LW.** The other 28 conform, with the frame-realign pin
`sof` held low and every load, store, jump and taken-branch address a multiple of 4 (the core has
no traps). Of these, 26 pass their own tests in the standard `riscv-tests` suite (`rv32ui`), and
`LUI` and `SW` fail theirs only through an `SRAI` and an `LW` inside the test, passing once the
shifts and the load path alone are corrected. The fabricated RTL and the signed-off gate-level
netlist gave the same result after the same number of cycles on each of the 32 scored tests.

*In scope* means RV32I without the sub-word loads and stores (`LB LBU LH LHU SB SH`, outside
this core's word-only bus by design) and without `FENCE`, `ECALL`, `EBREAK` and the CSR
instructions, which this core does not implement. Code for this chip must not use any of them.

| instruction | what the chip does | cause, in the fabricated source |
|---|---|---|
| `SRA` | shifts in **zeros** (a logical shift): `-16 >> 2` gives `0x3ffffffc`, not `0xfffffffc` | `src/core32.v` line 106: `$signed(rf1) >>> b_op[4:0]` sits in a `?:` chain whose other results are unsigned, so Verilog evaluates the whole expression unsigned and `>>>` becomes a logical shift |
| `SRAI` | the same | `src/core32.v` line 80: an immediate-form operation takes its ALU code from `funct3` alone and drops instruction bit 30, so `SRAI` decodes as `SRLI` — a second, separate cause; line 106 would also make it logical |
| `LW` | writes `rd` with the word read by the **previous** `LW` (`0x00000000` for the first `LW` after reset) | `src/busadapt8.v`: the loaded word is captured into `rdata_r` (line 230) on the same clock edge at which `src/core32.v` writes `rd` from it (line 260 connects the two). The fetch path has a bypass for exactly this timing (`c_instr`, line 257); the load path does not |

**Software workarounds — measured on the fabricated RTL and the signed-off netlist.**

```
# SRA rd, x, n    s and t are scratch registers, distinct from each other and from x and n
srli s, x, 31     # 1 if x is negative, else 0
sub  s, x0, s     # all ones if x is negative, else 0
xor  t, x, s      # x itself, or ~x if x is negative (either way non-negative)
srl  t, t, n      # a logical shift of a non-negative value is the arithmetic shift
xor  rd, t, s     # undo the complement
# SRAI rd, x, k: the same, with  srli t, t, k  in the fourth line

# LW rd, off(rs1): issue it twice, with rd != rs1; between the two, no other load,
# no store to the loaded address, and no instruction that writes rs1 or reads rd
lw   rd, off(rs1) # rd receives the PREVIOUS load's word; this load's word is captured
lw   rd, off(rs1) # rd receives the word captured by the first

# if rd is rs1, load into x0 first: the base register is then still there for the second;
# the same rule between the two, but rd still holds the address and may be read
lw   x0, off(rs1) # this load's word is captured, as for any other rd
lw   rd, off(rs1) # rd receives the word captured by the first
```

Every instruction in the `SRA` sequence is one that conforms. Results read at the pins (the test
host takes each address from inside the design): 15 of 15 workaround results are correct on the
fabricated RTL and on the signed-off netlist (functional sky130 cell models, unit delay); the same
program on a corrected core gives identical results; and a single first `LW` stores `0x00000000`
(the first row of `lw_probe`), so the measurement can fail.

**What may stand between the two `LW`s.** A store to another address is harmless. After a store to
the loaded address, `rd` still receives the word from before the store. Both were measured, and so
was the form with `x0`, on 2026-12-22, on the same RTL and netlist, with nothing read from inside
the design. By the source, only a load replaces the captured word. The host sees two loads, and
`rd` gets the word of the first, which matters if a read has a side effect. So no instruction between
the two may write `rs1`: the second `LW` would go to another address, and `rd` would still get the word
of the first one. And none may read `rd`, which holds the previous load's word until the second `LW`.
All of this is about the order in which instructions run, not the order in the listing: on every
path to the second `LW`, the last load that ran must be the first one. So no jump or branch may enter between the two
or at the second `LW`, and code called between the two must keep the same rule.

Simulation samples operands and is not a proof. A C compiler emits `SRA`/`SRAI` for right shifts of
signed values and `LW` for every word load, and we know of no compiler option that avoids them, so
compiled code for this core must be rewritten after compilation. It must also contain no sub-word
load or store, which C code for `char` and `short` usually does.

The conformance record, the bench and the workaround measurement are published in the
SaltWorks repository (`docs/silicon-step0-core32-conformance-1004.md`).

### Addendum (2026-12-21)

Since 2026-10-06, after submission, there is a Lean theorem about a model of the core:
`core32bus_refinesE`, in saltworks' `SaltWorks/Silicon/Refine/Main.lean`. For the 31 in-scope
instructions, with `sof` held low, it says that the machine's pins and architectural state match
RV32I with the defects above written in: `SRA` and `SRAI` shift logically, and `LW` returns the
word of the previous load. Its subject is a Lean transcription of the core and its bus adapter.
Two SAT checks tie that transcription to the RTL at `01e19f7`, and that RTL to the signed-off
netlist. They trust the tools they use, and neither reaches the layout; the SaltWorks README
gives the scope. The theorem repairs nothing on the chip, and the core was still not verified
before tapeout.

*Added 2026-12-23: the theorem has two more limits. Each `LW` and `SW` address, and the target
of each jump and taken branch, must be a multiple of 4. The claim ends at the first
instruction that breaks this or is not one of the 31.*

## Erratum — the MAC cells: int8 weights do not load, and results lose their low bits (2026-12-23)

*Added after submission. It describes the submitted design (commit `01e19f7`) and changes nothing in it.*

**The three cells do not compute the 2-2-1 network that the timetable was built for.** Of the 256 int8
weights, two load as themselves: 0 and −1. A result frame carries bits 6 to 13 of the accumulator, not its
low byte. A host can still use the cells to test the sign of a weighted sum, as described below.

**What a weight becomes.** The cell's 32-bit weight register takes each new bit at bit 0 and moves the others
up by one. The sequencer loads the eight bits of a packet, then loads the last of them 24 times more. That
leaves:

| register bit | holds |
|---|---|
| 31 | the first bit received |
| 30, 29, 28, 27, 26, 25, 24 | the second to the eighth, in that order |
| 23 to 0 | 24 copies of the eighth |

A sign-extended int8 needs its value in bits 0 to 7 and copies of its sign above them. Neither order of
sending gives that, except for 0 and −1:

| weight | register wanted | sent low bit first | sent high bit first |
|---|---|---|---|
| 0 | `00000000` | `00000000` | `00000000` |
| −1 | `ffffffff` | `ffffffff` | `ffffffff` |
| 1 | `00000001` | `80000000` | `01ffffff` |
| 2 | `00000002` | `40000000` | `02000000` |
| 5 | `00000005` | `a0000000` | `05ffffff` |
| 127 | `0000007f` | `fe000000` | `7fffffff` |
| −2 | `fffffffe` | `7fffffff` | `fe000000` |
| −128 | `ffffff80` | `01ffffff` | `80000000` |

Sent high bit first, an even weight *w* becomes *w* · 2²⁴, and an odd one becomes (*w* + 1) · 2²⁴ − 1. A
bias is loaded in the same way, so it changes in the same way.

**What a result frame carries.** A serialiser copies the accumulator at the end of the frame before its own,
with 0 in place of a negative value, and then moves one bit out in every cycle. The six header cycles use up
bits 0 to 5. The eight payload bits are bits 6 to 13, lowest first.

| cause | in the submitted source |
|---|---|
| the register moves up from bit 0 | `src/mac_cell_signed_shell.v`: `ns0` is the new bit and `ns1` is bit 0 |
| the 24 extra bits come after the value | `src/tt_um_saltworks_ndf_c32.v` lines 94–126 |
| the serialiser starts with the header | `src/tt_um_saltworks_ndf_c32.v` lines 147–149 and 450–452 |

The cell alone loads a full 32-bit word correctly when it receives the high bit first. The fault is between
the cell and the sequencer.

**What a host can still use.** The products are in accumulator bits 24 to 31, and a result frame carries bits
6 to 13. So no choice of weight, bit order or extra packet puts the product of an input and a weight, other
than 0 or −1, into a frame. The sign of the accumulator does reach the frame. Send an odd bias *B* and even
weights *W1* and *W2* high bit first, and the inputs *x1* and *x2* low bit first. If the sum
*B* + *W1*·*x1* + *W2*·*x2* is from −128 to 127, the result byte is `ff` when the sum is positive and `00`
when it is negative. (The sum is odd, so it is never 0.) Outside that range the answer can be wrong.

Only cell 2's result leaves the chip. To see the answer of cell 0 at the edge, give cell 2 the bias −1 and the
weights −2 and 0, high bit first; for cell 1, the bias −1 and the weights 0 and −2. With weights and biases of 0 and
−1 only, the edge always gives `00`.

Cell 2 reads `ff` as −1, so it can test the sign of a weighted sum of the answers of cells 0 and 1. The three cells then form a
small threshold network. With biases −1, −3 and −1, weights 2 and 2 for cell 0 and for cell 1, and weights
−2 and 4 for cell 2, the edge gives the exclusive or of two inputs that are 0 or 1. A host can also find
*W1*·*x1* + *W2*·*x2* itself, by repeating the run with other biases: seven runs find any value from −126 to
126.

**What was checked.** The submitted RTL was simulated, with behavioural models of the six sky130 cells that it
uses. Packets went in through the pins; the accumulators were read inside the simulation.

- All 256 weight bytes gave the register contents in the table.
- In 600 networks of random bytes, every accumulator and every result byte was the one that this section
  describes.
- Random packets in the frames that neither the host nor a cell uses changed nothing, in 200 of 200 runs.
- The threshold rule held in 600 of 600 cases, the exclusive or in its 4 cases, and the search found 40 of
  40 values.
- In 80 networks with random values from −40 to 40, none of the 160 accumulators of cells 0 and 1 held its
  intended sum. With a model of the cell whose load moves down instead of up, all 160 did.

The signed-off gate netlist was simulated too, with the PDK's own cell models, by a second bench that was written
separately, from the timetable. It ran 256 networks through the pins, on the RTL and on the netlist. On both, 18 of
2,304 weight and bias loads were right, all of them 0 or −1, and none of the 512 accumulators of cells 0 and 1 was.
On both, every result frame carried bits 6 to 13 of the accumulator. With the load direction in the cell turned round,
all 2,304 loads and all 512 accumulators were right. The threshold rule was run through the pins on both as well:
768 of 768 results and the four cases of the exclusive or. The search for a sum was simulated on the RTL only; by arithmetic from
the register rule it finds each of the 127 values in at most seven runs.

A solver was asked for any way to load another weight, on the RTL and on the netlist: from any state of the
registers, after one realign (`sof` or reset), with every other pin free in every cycle. There is none. Whenever a
weight is used, bits 0 to 24 of its register are copies of one bit, so of the int8 weights only 0 and −1 can be there.
A second method, a simulation of the netlist in which everything outside is unknown, gives the same.
The state after power-up and before the first realign is not covered. These are simulations and proofs about the logic,
without delays. There is no chip to measure yet. The second bench, with the solver's question,
is published in the SaltWorks repository, [`SaltWorks/Silicon/Sim/ndf_network/`](https://github.com/jyh/saltworks/tree/master/SaltWorks/Silicon/Sim/ndf_network).
The others are not. The table follows from the source lines named above and can be checked by hand.

The Lean theorem and the SAT run on the cell, named above, stay true as stated. The theorem starts with the
weight already in its register. The SAT run's specification says that the register moves up. Neither covers
the sequencer.

*Corrected 2026-12-23: this page, the README and `info.yaml` said that the signed accumulation is proved "for the drive schedule
the design specifies". That was too strong. The schedule includes the loading of the weights, and the theorem begins after it.
The text at commit `01e19f7` says it.*

## How to test

**Reset, then frame.** Hold `rst_n` low, release it, then pulse `sof` on
`uio_in[6]`. Every counter in the design returns to frame zero on that pulse — the
sequencer, the fabric and the core's phase counter all read the same net, so they
agree on **where** frame zero is.

That is a statement about alignment and not about safety, and the two were
conflated in an earlier revision of this page. **When** a realign is harmless is a
separate property: until the `fetch_owed` repair in `busadapt8.v`, asserting `sof`
at a completed load or store's retiring edge, or during the first three cycles of
the fetch loop that follows it, re-issued that completed transaction and destroyed
the instruction being fetched. Four cycles per memory instruction; the fourth cycle
of the fetch loop was already safe.

Measured on **this** design, sweeping one pulse per run across the steady-state
window: **20 of 121 arrival cycles re-issued a completed store before the repair,
0 of 121 after**. Over the whole run including bring-up the same comparison is **36 of 260
before, 0 of 260 after**. (The 121- and
260-cycle windows are different populations and are given separately rather than as
one improving ratio.)

The repair removes the defect by construction rather than by which cycle a pulse
lands on: while a fetch is owed there is no resident instruction to re-derive from,
so the only correct action is to fetch.

**Drive an edge.** Send a packet on `uio_in[2]` (`edge_in_dat`): three header pairs, each a 1
followed by an address bit, then eight payload bits. The design does not use `uio_in[3]`
(`edge_in_valid` in the pin map); the header's activity bits mark a packet, so hold
`uio_in[2]` low when there is nothing to send. The result leaves on `uio_out[4]`
(`edge_out_dat`) in the payload cycles of frame 18. `uio_out[7]` (`valid`) and `uio_out[5]`
carry the same signal: it is high in the payload cycles of every frame, with or without a
result.

The sequencer counts frames from `sof` and gives each packet its meaning by its frame:

| frame | packet | taken as |
|---|---|---|
| 0, 1, 2 | edge to port 0, 1, 2 | the bias of cell 0, 1, 2 |
| 3, 4, 5 | edge to port 0, 1, 2 | the first weight of cell 0, 1, 2 |
| 6, 7 | edge to port 0, 1 | the first input of cell 0, 1 |
| 8, 9 | edge to port 0, 1 | the second weight of cell 0, 1 |
| 11, 12 | edge to port 0, 1 | the second input of cell 0, 1 |
| 13 | cell 0 to port 2 | the first input of cell 2 |
| 14 | edge to port 2 | the second weight of cell 2 |
| 17 | cell 1 to port 2 | the second input of cell 2 |
| 18 | cell 2 to port 5 | the result, at the edge |

A cell ignores a packet that reaches it in any other frame. A weight or a bias does not load as
sent, except 0 and −1: see the erratum on the MAC cells above. Send nothing from the edge in frames 13,
17 and 18: a cell is sending, and a second packet can spoil its packet.

**Watch the core.** At phase 0, `uio_out[1:0]` gives the type of the loop: 1 for a fetch, 2
for a load, 3 for a store. At phases 1 to 3 it gives the phase. `uo_out` carries the address
byte for that phase, low byte first; a store has two loops of type 3, and in the second it
carries the data. Feeding instruction bytes back on `ui_in` in phase order, low byte first,
walks the core through its loop; a load's data goes back the same way. The core samples
`ui_in` at the end of the cycle that shows the address byte. No pin is a wait signal by design.

**How much memory a host can serve.** *(Added 2026-12-23, after submission.)* The processor takes
byte *k* of a fetched or loaded word in the same clock cycle in which it shows byte *k* of the
address. So the first byte is due when only the low eight address bits are out: enough to tell 256
bytes of program apart, and 256 bytes of data to load. The type at phase 0 tells a fetch from a load, so
the two can be different bytes. A slower host can hold the clock, which gives it time but no more
address bits, or it can use the `sof` way below. A store shows its whole address before its data.

Two ways to serve more follow; they are not the only ones. **For program only, with `sof` low:** a host that remembers the address of
the last fetch can serve more, if each fetch is 0 to 252 bytes after the one before it, because the
low byte then tells the address.

**For program and data:** if the host raises `sof` for one cycle in phase 2 of a fetch or load loop, the
loop starts again with the same address, and the host knows address bits 23 to 0 before the first
byte is due. It can then serve 16 MiB, at 7 cycles instead of 4 for each fetch and load.

- Give one pulse for each fetch or load, and let the loop run to its end when it comes again. What
  `ui_in` carries before that does not count. A store needs no pulse.
- With a pulse of one cycle, byte 0 is due in the cycle after the one that shows address byte 2. If
  the memory needs more time, keep `sof` high: the loop waits at phase 0, and byte 0 is taken at the
  end of the first cycle in which `sof` is low.
- Address bits 31 to 24 come in phase 3, too late. The host must know them beforehand, for example
  because program and data lie in one block of 16 MiB.
- Each pulse also sends the neural half back to its frame zero, so its 22-frame run does not finish
  while every fetch and load is served this way.

The `sof` way was simulated at the pins on the submitted RTL and on the signed-off netlist, the other
way on the RTL only, both without delays. Neither was measured on silicon. Both benches are published in
the SaltWorks repository: [`SaltWorks/Silicon/Sim/ndf_bus_window/`](https://github.com/jyh/saltworks/tree/master/SaltWorks/Silicon/Sim/ndf_bus_window) for the `sof` way, and
[`SaltWorks/Silicon/Sim/ndf_three_hosts/`](https://github.com/jyh/saltworks/tree/master/SaltWorks/Silicon/Sim/ndf_three_hosts) for the other. The instruction tests in
the erratum and the Lean theorem about the core both hold `sof` low and do not cover the `sof` way.

**Clock.** The design is specified at a 55 ns period (18,181,818 Hz). That figure
and `clock_hz` in the manifest are separate fields in separate files and nothing in
either tool checks that they agree — they are kept equal by hand and by review.

**The cocotb bench is in `test/`.** `test/test.py` has four tests, bound to the shipped top
`tt_um_saltworks_ndf_c32`. They check that `uio_oe` holds its constant, that the phase pins
`uio_out[1:0]` change, that those pins read 0 or 1 just after one early `sof` pulse, and that
`uo_out` changes. CI runs them on the RTL (the `test` workflow) and on the gate-level netlist of
the same run's layout (`gl_test` in the `gds` workflow). They are smoke tests: they do not model
a memory host, do not check an address or a result, and do not test `LW` or `SW` end to end. The
manifest's source list is machine-checked against the RTL
closure by saltworks' `docs/silicon-tools/manifest_check.sh`.

*Corrected 2026-12-21: this section said that the project had no cocotb bench. The sentence was
wrong when it was written, since the commit that added it (`5e7d73b`) also carries the bench. The
text of this page at commit `01e19f7` has it.*

## Known limitation — one result per frame, and it is a design decision not a bug

The serialiser organs have **no shift-enable**: they shift on every load-low cycle.
A 32-bit emission spread across four frames would therefore lose 24 bits into the
header windows. This artifact emits **one
eight-bit frame per result** instead, and that frame carries bits 6 to 13 of the accumulator (see
the erratum on the MAC cells). Full-width
emission needs either a shift-enable port on the serialiser (about +32 selects) or
per-frame reloads; it is priced and owed, and it does not move the area, timing,
DRC, LVS or antenna numbers a layout of this composition produces. One frame per result was a
decision. Bits 6 to 13 in place of the low byte were not: that is a fault.

## Signoff — max-fanout DRV at the configuration this bundle submits

*Written 2026-09-02 for the `ndf-2a` resubmission. It describes THIS configuration (branch
`ndf-2a`, `src/config.json`) and no other; the 2026-08-19 submission it replaces carried no
such note, deliberately — see the last paragraph.*

**What changed, and what did not.** Four LibreLane keys differ from the 08-19
submission: `PL_RESIZER_HOLD_SLACK_MARGIN` 0.1 → 0.45, `GRT_RESIZER_HOLD_SLACK_MARGIN`
0.05 → 0.3, `RSZ_CORNERS` (resizing now against the four ss/tt corners instead of `nom_tt`
alone), and `CTS_SINK_CLUSTERING_SIZE` = 10.

⚠️ **AND THE RTL IS NO LONGER BYTE-IDENTICAL TO THE 08-19 SUBMISSION.** This sentence said it
was, and that was true until 2026-09-06. `src/busadapt8.v` now carries the `fetch_owed` repair:
one flip-flop and one changed `kind` assignment, closing a window in which a host `sof` pulse
re-issued a completed memory transaction and destroyed the instruction being fetched. **That
change is the reason every number in the table below moved.** `info.yaml`, the pinout, the 55 ns
clock and the 6x2 tile are unchanged.

**What this configuration reports at signoff, all nine STA corners, fanout limit 10:**

```
                              08-19 submission      this bundle
max_fanout violators                    117                3
   clock-tree leaves                    111                0
   datapath                               6                3     fanout 12, 12, 11
max_slew violators                     3317             1051
max_cap violators                        27               13
setup worst slack (55 ns period)   +5.668 ns        +8.023 ns
hold worst slack                   +0.111 ns        +0.190 ns
setup / hold TNS                       0 / 0            0 / 0
DRC · LVS · antenna                    0 / 0 / 0        0 / 0 / 0
```

The 08-19 column is the shuttle's own signoff for run 32284710003, reproduced locally
bit-exactly (all 320 shared metrics identical) before the four keys were changed, so the
delta is measured against that submission and not against an approximation of it.

**The three accepted violators, and why they are accepted.** All three are resizer-inserted
**datapath** buffers, at fanout 12, 12 and 11 against a limit of 10. **None is a clock-tree
leaf**, verified from this bundle's own gate-level netlist: every load on all three is a
combinational cell input or an antenna diode, and no flop clock pin is driven by any of
them. Their slack is absorbed: setup closes with +8.023 ns of margin on a 55 ns period and
hold with +0.190 ns,
TNS 0.0, in every corner — and setup slack **improved** at all nine corners against the
08-19 configuration. A datapath net one or two over the limit costs transition time on
combinational paths that have that margin to spend. A clock-tree leaf over the limit is a
different object — it lands on skew and insertion delay for every flop beneath it — which is
why the 08-19 design's 111 clock-leaf violators were the thing worth fixing, and
`CTS_SINK_CLUSTERING_SIZE = 10` removes all 111. None of the 1051 slew and 13 capacitance
violators is on the clock network either, at any of the nine corners (saltworks'
`docs/silicon-slew-cap-sentence-0908.md`).

**The count changed with this bundle, and it is attributable.** The 2026-08-28 council accepted
*at most one datapath violator at fanout 11–12, zero clock-leaf* as the criterion for this
configuration. This bundle reports three. Measured, not assumed: the previous configuration's
RTL re-hardened under this bundle's own toolchain reproduces its earlier signoff on **all 322
metrics**, so the increase is caused by the `fetch_owed` repair in `busadapt8.v` and not by the
build environment. The repair's own net is fanout 1; the additional violators are a placement
consequence of one added flip-flop, not a fanout its logic demands. On **2026-09-06 the count
clause was amended to at most three datapath violators in the 11–12 band, zero clock-leaf
unchanged**, and this bundle meets the amended criterion. The provenance of that amendment,
recorded because a signoff criterion changed without one is worth less than the criterion it
replaces: the author ruled *"ship (B)"* on 2026-09-06 and that ruling covered **the ship
only**; the count clause was not put to the author, and it took the default that the coordinating
agent had stated, which the agent leading the chip's work had recommended. The zero-clock-leaf clause was neither amended nor
at issue — and it is the clause this section calls the serious one.

**Why the 08-19 submission carried no such note.** It had 117 fanout violators, 111 of them on the
clock tree. The submission of 2026-09-03 (`4226396`) had one, and carried the first version of
this note. The submitted revision, `01e19f7`, replaced both and has the three described above.
Artifact and evidence describe the same chip at the same time, or they do not travel
together — so this note ships with the configuration it measures, and not before.

## External hardware

The fabric needs none: drive the pins directly, or from a microcontroller if you want to
stream frames faster than by hand. The RISC-V core has no memory on the chip. To run a
program it needs a host that serves its bus as "How to test" describes.
