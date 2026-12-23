# Testbench for `tt_um_saltworks_ndf_c32`

Four smoke tests, written with [cocotb](https://docs.cocotb.org/en/stable/), for the submitted
top module. [`tb.v`](tb.v) holds the module and [`test.py`](test.py) drives it. The tests check that

- `uio_oe` holds its constant, `10110011`;
- the pins `uio_out[1:0]` change within eight cycles;
- those pins read 0 or 1 just after one early `sof` pulse;
- `uo_out` changes within sixteen cycles.

They do not model a memory host, and they check no address and no result. They send no packet:
the packet pin, `uio_in[2]`, stays low. So they say nothing about the MAC cells, and they could not
see the second erratum in [`docs/info.md`](../docs/info.md).

## RTL

You need Icarus Verilog and Python. CI uses Python 3.11.

```sh
pip install -r requirements.txt
make
```

The two blocks emitted from Lean are built from sky130 cells. [`sky130_models.v`](sky130_models.v)
gives a simulation model of each of the six cells they use, so this run needs no PDK.

## Gate-level netlist

This run needs two things that the repository does not hold: the netlist, copied to
`test/gate_level_netlist.v`, and the sky130 PDK, with `PDK_ROOT` set to the directory that
holds `sky130A/`.

```sh
make GATES=yes
```

The netlist must have power pins. For the submitted design it is
`projects/tt_um_saltworks_ndf_c32/tt_um_saltworks_ndf_c32.v` in
[TinyTapeout/tinytapeout-sky-26c](https://github.com/TinyTapeout/tinytapeout-sky-26c).

## Results and waveforms

Each run writes `results.xml`, where a failed test is marked `failure`, and the waveform
`tb.vcd`. To look at the waveform:

```sh
gtkwave tb.vcd tb.gtkw
```

or `surfer tb.vcd`.

## In CI

The `test` workflow makes the RTL run on every push. The `gl_test` job of the `gds` workflow
makes the gate-level run on the netlist that the same workflow run produced.
