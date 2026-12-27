# OpenSchnapp wafer.space 1x1

OpenSchnapp is an open CMOS image sensor design for the **wafer.space 1×1 slot** on GlobalFoundries GF180MCU D. It scans **49,152 pixels** through four parallel readout channels. Each channel exposes both a raw source-follower voltage and a buffered voltage. A board-level ADC samples the analog outputs using the chip’s digital strobe.

This repository integrates the readout controller, pixel macro and pad ring and builds the complete chip with LibreLane. The dimensions and timing below describe the design. Optical response and silicon performance require measurement.

## How a frame is read

The [array configuration](librelane/config_openschnapp.yaml) selects the `generic-column` topology and `nd2ps_15um` pixel family. The array has 192 rows and 256 columns on a 15 µm pitch. Its logical coordinates are independent of the macro’s 90° layout rotation.

The [controller](src/cis_ctrl/cis_ctrl.sv) divides the columns into four groups of 64. For each local column index `c` from 0 to 63, it selects one column per group, leaves every row off for one dwell, then scans rows 0 through 191. For example, the first active dwell reads row 0 of columns 0, 64, 128 and 192 simultaneously.

| Channel | Logical column | Raw `sf_out` | Buffered `buf_out` |
| --- | --- | --- | --- |
| 0 | `c` | `analog_PAD[0]` | `analog_PAD[1]` |
| 1 | `64 + c` | `analog_PAD[2]` | `analog_PAD[3]` |
| 2 | `128 + c` | `analog_PAD[4]` | `analog_PAD[5]` |
| 3 | `192 + c` | `analog_PAD[6]` | `analog_PAD[7]` |

### Board interface

The [chip core](src/chip_core.sv) connects the controller and macro to the [top-level pads](src/chip_top.sv).

| Pad | Function |
| --- | --- |
| `clk_PAD` | Readout clock |
| `rst_n_PAD` | Active-low controller reset |
| `input_PAD[0]` | Active-high global pixel reset, independent of controller reset |
| `input_PAD[2]` | Rising edge requests a frame while idle |
| `input_PAD[4:3]` | Dwell selection. Codes 0, 1, 2 and 3 select 1, 4, 16 and 64 clock cycles respectively |
| `bidir_PAD[0]` | Sample strobe, high in the last clock cycle of each active row dwell |

Keep the dwell selection stable for several clocks before frame start. With **one clock per dwell**, the strobe stays high across consecutive rows. Sample on each valid clock cycle in this mode. Counting rising edges alone would miss rows.

A frame takes `64 × (1 + 192) = 12,352` dwell periods, including 64 padding periods. At the [configured 1 MHz clock](librelane/config.yaml) and four clocks per dwell, the scan lasts 49.408 ms, excluding trigger synchronization and time between frames. This calculation describes [sequencer timing](src/cis_ctrl/sequencer.sv) only. Allow for analog settling and ADC acquisition time when choosing a clock and dwell.

## Getting started

Install [Nix](https://nixos.org/download/) with flakes enabled. Run the following from a new checkout. The [development shell](flake.nix) supplies the toolchain and sets `PDK_ROOT`. Ciel installs the PDK revision pinned in the [Makefile](Makefile).

```sh
git clone --recurse-submodules https://github.com/baal86/ws-openschnapp-1x1.git
cd ws-openschnapp-1x1
nix develop
make clone-pdk
```

For an existing checkout, run `git submodule update --init --recursive` after changing revisions. Keep the analog submodule at the commit recorded by this repository.

### Check the digital control path

```sh
make lint-cis-ctrl
make sim-cis-ctrl
make sim
```

The [controller tests](cocotb/cis_ctrl_tb.py) exercise the sequencer in isolation. The [chip-level cocotb tests](cocotb/chip_top_tb.py) drive the pads and check reset, scan order, dwell and strobe behavior. `make sim` generates the macro views and uses a black box for the pixel array. Use analog verification to examine pixel voltages.

### Generate and verify the analog macro

The [analog submodule](https://github.com/baal86/ws-openschnapp-analog) owns the pixel cells, schematics, layouts, generator and Averif benches. This repository supplies the array configuration. From the chip repository root, use an absolute path because Make changes directories.

```sh
export CONFIG="$PWD/librelane/config_openschnapp.yaml"
make -C openschnapp generate
make -C openschnapp gds
make -C openschnapp lvs
make -C openschnapp verify VIEW=both
```

The macro views land in `openschnapp/build/`. The `gds` target exports both GDS and LEF. The verification deck runs schematic and parasitic-extracted simulations. Use `make -C openschnapp verify-view VIEW=both` to open the saved scorecards. See the [analog documentation](https://github.com/baal86/ws-openschnapp-analog/blob/74c26c69d036c002d9fb8b159ae95ad8621e7ebd/README.md) for individual DUTs and model assumptions.

### Build the chip

Once the macro views exist, run the same implementation and gate-level simulation targets as CI.

```sh
make librelane-condensed
make sim-gl
```

LibreLane uses the [slot definition](librelane/slots/slot_1x1.yaml), [chip configuration](librelane/config.yaml) and [timing constraints](librelane/chip_top.sdc). Inspect the latest run with `make librelane-klayout` or `make librelane-openroad`. Run directories are under `librelane/runs/` and exported views are under `final/`.

## Continuous integration

[CI](.github/workflows/ci.yml) runs on pull requests and manual dispatch. It verifies the macro, runs RTL simulation, implements the chip and runs gate-level simulation. The [wafer.space precheck](.github/workflows/precheck.yml) follows a successful chip job.

Download available artifacts from the [workflow runs](https://github.com/baal86/ws-openschnapp-1x1/actions/workflows/ci.yml).

| Artifact | Contents |
| --- | --- |
| `openschnapp_analog_scorecards` | Averif scorecards and plots, including available results after a verification failure |
| `openschnapp_gds` | Chip layout from `final/gds/` |
| `openschnapp_image` | Layout renders from `final/render/` |

## License and credits

OpenSchnapp builds on the wafer.space GF180MCU project template. See [AUTHORS.md](AUTHORS.md) for attribution and [LICENSE](LICENSE) for the Solderpad Hardware License v2.1. Individual files carry their own SPDX notices. The [analog submodule license](https://github.com/baal86/ws-openschnapp-analog/blob/74c26c69d036c002d9fb8b159ae95ad8621e7ebd/LICENSE) also uses Solderpad v2.1.
