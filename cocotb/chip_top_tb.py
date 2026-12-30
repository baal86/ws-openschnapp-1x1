# SPDX-FileCopyrightText: © 2026 Openschnapp Contributors
# SPDX-License-Identifier: Apache-2.0

"""Chip-level tests for chip_top.

The chip is driven only through its pads. The pixel array is a blackbox, so
its input ports (row_select / col_select / col_reset) are observed directly
on the ip_pixel_array instance. This checks the complete path
pad -> chip_core wiring -> cis_ctrl -> array ports, including pad mapping:

  input[0] = pix_rst     input[2] = frame_start input[4:3] = dwell_sel
  input[1], input[5..] unused                   bidir[0] = strobe (others 0)

There is no busy pad. A frame is running exactly while a column is selected,
so the tests read frame activity from the array's col_select port.
"""

import os
import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, Timer, ValueChange, with_timeout
from cocotb_tools.runner import get_results, get_runner

sim = os.getenv("SIM", "verilator")
gl = os.getenv("GL", False)
pdk_root = os.getenv("PDK_ROOT", Path(__file__).resolve().parent / "../gf180mcu")
pdk = os.getenv("PDK", "gf180mcuD")
scl = os.getenv("SCL", "gf180mcu_fd_sc_mcu7t5v0")
pad = os.getenv("PAD", "gf180mcu_fd_io")
sram = os.getenv("SRAM", "gf180mcu_fd_ip_sram")
slot = os.getenv("SLOT", "1x1")

hdl_toplevel = "chip_top"

# Input pad indices (see chip_core.sv)
IN_PIX_RST = 0
IN_FRAME_START = 2
IN_DWELL_LSB = 3  # dwell_sel = input[4:3]
IN_UNUSED_LOW = (1,)  # input[1]: was seq_rst, now unused
IN_FIRST_UNUSED = 5
BIDIR_STROBE = 0

# Array organisation (must match ip_pixel_array / cis_ctrl defaults)
COLS_PER_CH = 64


class Chip:
    """Pad-level driver/monitor. All inputs change and all outputs are sampled
    on the falling clock edge, so pad model delays never race the clock."""

    def __init__(self, dut):
        self.dut = dut
        self.n_inputs = len(dut.input_PAD)
        self.n_bidir = len(dut.bidir_PAD)
        self._inputs = 0
        # Pixel array instance: hierarchical in RTL, escaped flat name in GL.
        if gl:
            class _GLArray:
                row_select = dut.tb_row_select
                col_select = dut.tb_col_select
                col_reset  = dut.tb_col_reset
            self.array = _GLArray
        else:
            self.array = dut.i_chip_core.u_pixel_array
        self.n_rows = len(self.array.row_select)
        self.n_cols = len(self.array.col_select)
        self.n_ch = self.n_cols // COLS_PER_CH

    # ---------------- stimulus ----------------

    def set_input(self, bit, value):
        if value:
            self._inputs |= 1 << bit
        else:
            self._inputs &= ~(1 << bit)
        self.dut.input_PAD.value = self._inputs

    def set_dwell(self, dwell):
        self.set_input(IN_DWELL_LSB, dwell & 1)
        self.set_input(IN_DWELL_LSB + 1, (dwell >> 1) & 1)

    async def cycles(self, n=1):
        for _ in range(n):
            await FallingEdge(self.dut.clk_PAD)

    async def start_up(self):
        """Power, clock, and a reset through rst_n_PAD."""
        self.dut.input_PAD.value = 0
        self.dut.rst_n_PAD.value = 0
        if gl:
            self.dut.VDD.value = 1
            self.dut.VSS.value = 0
        cocotb.start_soon(Clock(self.dut.clk_PAD, 156.25, "ns").start())
        await self.cycles(5)
        self.dut.rst_n_PAD.value = 1
        await self.cycles(8)  # reset synchronizer release (4 stages) + margin

    async def pulse_reset(self, hold=2, settle=8):
        """Pulse rst_n_PAD low (aborts a running scan)."""
        self.dut.rst_n_PAD.value = 0
        await self.cycles(hold)
        self.dut.rst_n_PAD.value = 1
        await self.cycles(settle)

    # ---------------- observation ----------------

    @property
    def strobe(self):
        return int(self.dut.bidir_PAD.value) >> BIDIR_STROBE & 1

    @property
    def scanning(self):
        """A frame is running (cis_ctrl busy): exactly while a column is selected."""
        return int(self.col_select() != 0)

    def bidir(self):
        """All bidir pads; int() fails on X/Z, i.e. if a pad is not driven."""
        return int(self.dut.bidir_PAD.value)

    def row_select(self):
        return int(self.array.row_select.value)

    def col_select(self):
        return int(self.array.col_select.value)

    def col_reset(self):
        return int(self.array.col_reset.value)

    def expected_col(self, col):
        return sum(1 << (ch * COLS_PER_CH + col) for ch in range(self.n_ch))

    def check_idle(self, where=""):
        assert self.row_select() == 0, f"{where}: row_select not idle: {self.row_select():#x}"
        assert self.col_select() == 0, f"{where}: col_select not idle: {self.col_select():#x}"
        assert self.strobe == 0, f"{where}: strobe pad high"

    def tick_index(self):
        """Scan position from the array ports: col * (n_rows + 1) + slot,
        slot 0 = padding tick, slot r+1 = row r. Checks one-hot row select and
        identical column select in every channel."""
        row = self.row_select()
        col_sel = self.col_select()
        assert row & (row - 1) == 0, f"row_select not one-hot: {row:#x}"
        col_ch = col_sel & ((1 << COLS_PER_CH) - 1)
        assert col_ch and col_ch & (col_ch - 1) == 0, f"col_select not one-hot: {col_sel:#x}"
        col = col_ch.bit_length() - 1
        assert col_sel == self.expected_col(col), (
            f"col_select differs between channels: {col_sel:#x}"
        )
        return col * (self.n_rows + 1) + row.bit_length()

    @property
    def frame_ticks(self):
        return COLS_PER_CH * (self.n_rows + 1)

    async def wait_scanning(self, value, timeout=100_000):
        for n in range(timeout):
            if self.scanning == value:
                return n
            await self.cycles()
        raise AssertionError(f"Timeout waiting for scanning == {value}")

    async def start_frame(self):
        """Rising edge on frame_start; returns in the first cycle of the frame."""
        self.set_input(IN_FRAME_START, 0)
        await self.cycles(4)
        self.set_input(IN_FRAME_START, 1)
        await self.wait_scanning(1, timeout=20)

    async def measure_tick_period(self, n=4, timeout=5000):
        """Cycles between consecutive changes of the array row_select."""
        prev, count, periods = self.row_select(), None, []
        for _ in range(timeout):
            await self.cycles()
            if count is not None:
                count += 1
            cur = self.row_select()
            if cur != prev:
                if count is not None:
                    periods.append(count)
                    if len(periods) == n:
                        return periods
                count, prev = 0, cur
        raise AssertionError(f"Timeout measuring tick period, got {periods}")


@cocotb.test()
async def test_idle_after_reset(dut):
    """After rst_n the array is deselected, nothing is reset, and all bidir
    pads are actively driven low (strobe = 0, unused outputs = 0)."""
    chip = Chip(dut)
    await chip.start_up()

    for _ in range(20):
        chip.check_idle("after reset")
        assert chip.col_reset() == 0, "col_reset active after reset"
        assert chip.bidir() == 0, f"bidir pads not all 0: {chip.bidir():#x}"
        await chip.cycles()

    if not gl:
        core = dut.i_chip_core
        assert int(core.input_pu.value) == 0 and int(core.input_pd.value) == 0, "input pulls enabled"
        assert int(core.bidir_oe.value) == (1 << chip.n_bidir) - 1, "bidir pads not all outputs"
        assert int(core.bidir_pu.value) == 0 and int(core.bidir_pd.value) == 0, "bidir pulls enabled"


@cocotb.test()
async def test_pix_rst_pad(dut):
    """input[0] drives col_reset of all columns, combinationally (no clock
    edge needed), also while the chip is in reset."""
    chip = Chip(dut)
    await chip.start_up()
    all_cols = (1 << chip.n_cols) - 1

    for in_reset in (False, True):
        dut.rst_n_PAD.value = 0 if in_reset else 1
        await chip.cycles(2)
        chip.set_input(IN_PIX_RST, 1)
        await Timer(5, "ns")  # > pad model delay (#1), < half clock period
        assert chip.col_reset() == all_cols, f"col_reset not all 1 (in_reset={in_reset})"
        chip.set_input(IN_PIX_RST, 0)
        await Timer(5, "ns")  # > pad model delay (#1), < half clock period
        assert chip.col_reset() == 0, f"col_reset not all 0 (in_reset={in_reset})"

    # pix_rst must not start or disturb the sequencer.
    dut.rst_n_PAD.value = 1
    await chip.cycles(8)
    chip.check_idle("after pix_rst")


@cocotb.test()
async def test_full_frame_via_pads(dut):
    """One complete frame at dwell 0, started via the frame_start pad, checked
    at the array ports every clock: correct scan order, one-hot selection,
    frame exactly frame_ticks long, idle afterwards. At dwell 0 every row
    step is one cycle long, so the strobe pad is high in every row step and
    low in every padding step."""
    chip = Chip(dut)
    await chip.start_up()
    chip.set_dwell(0)
    await chip.start_frame()

    frame_cycles = 0
    expected = 0
    while chip.scanning:
        idx = chip.tick_index()
        assert idx == expected, f"Scan order: expected tick {expected}, got {idx}"
        is_row_step = idx % (chip.n_rows + 1) != 0
        assert chip.strobe == int(is_row_step), (
            f"Tick {idx}: strobe pad {chip.strobe}, expected {int(is_row_step)}"
        )
        expected += 1
        frame_cycles += 1
        await chip.cycles()
        assert frame_cycles <= chip.frame_ticks, "frame longer than frame_ticks"

    assert frame_cycles == chip.frame_ticks, (
        f"Frame lasted {frame_cycles} cycles, expected {chip.frame_ticks}"
    )
    for _ in range(10):
        chip.check_idle("after frame")
        await chip.cycles()


@cocotb.test()
async def test_strobe_pad(dut):
    """One complete frame at dwell 1 (4 cycles per step), checked every clock:
    the strobe pad is high only in the last cycle of each row step, never in
    padding steps, and pulses once per pixel row step."""
    chip = Chip(dut)
    await chip.start_up()
    chip.set_dwell(1)
    await chip.cycles(4)
    await chip.start_frame()

    steps_per_col = chip.n_rows + 1
    strobes = 0
    for n in range(chip.frame_ticks * 4):
        step, phase = divmod(n, 4)
        expected = int(step % steps_per_col != 0 and phase == 3)
        assert chip.strobe == expected, (
            f"Cycle {n} (step {step}, phase {phase}): strobe pad {chip.strobe}, expected {expected}"
        )
        strobes += chip.strobe
        await chip.cycles()

    assert strobes == COLS_PER_CH * chip.n_rows, f"{strobes} strobe pulses in one frame"
    for _ in range(10):
        chip.check_idle("after frame")
        await chip.cycles()


@cocotb.test()
async def test_dwell_pads(dut):
    """dwell_sel pads input[4:3] set the tick length 4^dwell. Using dwell 1
    and 2 checks the bit order of the two pads."""
    chip = Chip(dut)
    await chip.start_up()

    for dwell in (1, 2, 0):
        chip.set_dwell(dwell)
        await chip.cycles(4)  # dwell must be stable before frame_start
        await chip.start_frame()
        periods = await chip.measure_tick_period(n=4)
        assert all(p == 4**dwell for p in periods), (
            f"dwell pads = {dwell}: expected {4**dwell} cycles/tick, got {periods}"
        )
        # Abort the frame to keep the test short.
        await chip.pulse_reset()
        chip.check_idle(f"after dwell {dwell}")


@cocotb.test()
async def test_abort_via_pads(dut):
    """rst_n aborts a running scan; the array is
    deselected, the chip stays idle, and the next frame starts from row 0 /
    column 0."""
    chip = Chip(dut)
    await chip.start_up()
    chip.set_dwell(0)

    for name in ("rst_n",):
        await chip.start_frame()
        await chip.cycles(chip.frame_ticks // 2)
        assert chip.scanning == 1
        mid = chip.tick_index()
        dut._log.info(f"Aborting with {name} at tick {mid}/{chip.frame_ticks}")

        dut.rst_n_PAD.value = 0
        await chip.cycles(3)
        chip.check_idle(f"{name} asserted")

        dut.rst_n_PAD.value = 1
        # frame_start pad is still high: no frame may start by itself.
        for _ in range(20):
            await chip.cycles()
            chip.check_idle(f"after {name} release")

        # Next frame starts from the beginning.
        await chip.start_frame()
        for expected in range(chip.n_rows + 2):
            idx = chip.tick_index()
            assert idx == expected, f"Restart after {name}: expected tick {expected}, got {idx}"
            await chip.cycles()

        await chip.pulse_reset()


@cocotb.test()
async def test_unused_inputs_ignored(dut):
    """Toggling the unused input pads (input[1], input[5..]) randomly during a scan
    has no effect: the scan advances exactly one tick per clock and pix_rst
    stays inactive."""
    chip = Chip(dut)
    await chip.start_up()
    chip.set_dwell(0)
    await chip.start_frame()

    rng = random.Random(1234)
    prev = chip.tick_index()
    for _ in range(min(500, chip.frame_ticks - 10)):
        for bit in (*IN_UNUSED_LOW, *range(IN_FIRST_UNUSED, chip.n_inputs)):
            chip.set_input(bit, rng.getrandbits(1))
        await chip.cycles()
        idx = chip.tick_index()
        assert idx == prev + 1, f"Scan disturbed by unused inputs: {prev} -> {idx}"
        assert chip.col_reset() == 0, "col_reset toggled by unused inputs"
        assert chip.scanning == 1
        prev = idx

@cocotb.test(skip=bool(gl))
async def test_analog_readout_smoke_test(dut):
    """Read the first pixel of each channel after pixel reset."""
    chip = Chip(dut)
    await chip.start_up()

    chip.set_dwell(3)

    # Reset all pixels
    chip.set_input(IN_PIX_RST, 1)
    await chip.cycles(10)
    chip.set_input(IN_PIX_RST, 0)
    await chip.cycles(10)

    # Start readout and wait for the first valid sample
    await chip.start_frame()
    await chip.cycles(256)

    # Sample analog outputs
    for ch in range(chip.n_ch):
        sf = chip.array.sf_out[ch].value
        buf = chip.array.buf_out[ch].value

        dut._log.info(
            f"Channel {ch}: sf_out={sf:.6f} V, buf_out={buf:.6f} V"
        )

        assert 0.0 < sf < 3.3, f"Invalid SF voltage on channel {ch}"
        assert 0.0 <= buf < 3.3, f"Invalid buffer voltage on channel {ch}"

@cocotb.test(skip=bool(gl))
async def test_analog_charge_injection(dut):
    """Inject charge into channel 2, row 1 and verify analog readout."""
    chip = Chip(dut)
    await chip.start_up()
    chip.set_dwell(3)

    # Reset all pixels
    chip.set_input(IN_PIX_RST, 1)
    await chip.cycles(10)
    chip.set_input(IN_PIX_RST, 0)
    await chip.cycles(10)

    # Inject 10 fC into channel 2, row 1
    ch = 2
    col = ch * COLS_PER_CH
    row = 1
    charge_fc = 10.0

    chip.array.charge_fc[col][row].value = charge_fc
    await chip.cycles(2)

    # Verify independent pixel storage
    assert chip.array.charge_fc[col][row].value == charge_fc
    assert chip.array.charge_fc[0][0].value == 0.0
    assert chip.array.charge_fc[col][0].value == 0.0
    assert chip.array.charge_fc[0][row].value == 0.0

    await chip.start_frame()

    # Wait for the selected pixel
    for _ in range(256):
        if chip.strobe and chip.tick_index() == row + 1:
            break
        await chip.cycles()
    else:
        raise AssertionError("Timeout waiting for selected pixel")

    sf = [chip.array.sf_out[i].value for i in range(chip.n_ch)]
    buf = [chip.array.buf_out[i].value for i in range(chip.n_ch)]

    for i in range(chip.n_ch):
        dut._log.info(
            f"Channel {i}: sf_out={sf[i]:.6f} V, "
            f"buf_out={buf[i]:.6f} V"
        )

    dut._log.info(f"SF signal: {(sf[0] - sf[ch]) * 1e3:.3f} mV")
    dut._log.info(f"BUF signal: {(buf[ch] - buf[0]) * 1e3:.3f} mV")

    assert sf[ch] < sf[0], "No SF response"
    assert abs(buf[ch] - buf[0]) > 1e-6, "No buffered response"

    for i in range(chip.n_ch):
        if i != ch:
            assert abs(sf[i] - sf[0]) < 1e-6
            assert abs(buf[i] - buf[0]) < 1e-6

@cocotb.test(skip=bool(gl))
async def test_analog_crocodile(dut):
    """Inject a 256 x 192 frame and reconstruct both analog outputs at each strobe."""
    import csv
    from math import isfinite, sqrt
    from pathlib import Path
    from PIL import Image

    chip = Chip(dut)
    width, height = 256, 192
    assert (chip.n_cols, chip.n_rows, chip.n_ch, COLS_PER_CH) == (width, height, 4, 64)
    with Image.open(Path(__file__).with_name("crocodile.png")) as image:
        assert image.mode == "L" and image.size == (width, height)
        pixels = image.tobytes()

    await chip.start_up()
    chip.set_dwell(2)
    chip.set_input(IN_PIX_RST, 1)
    await chip.cycles(10)
    chip.set_input(IN_PIX_RST, 0)
    await chip.cycles(10)
    assert chip.col_reset() == 0

    # Pixel storage is [column][row]. Image bytes are row-major.
    dut._log.info("Injecting crocodile image into pixel array")
    full_scale_fc = 10.0
    for x in range(width):
        column = chip.array.charge_fc[x]
        for y in range(height):
            column[y].value = pixels[y * width + x] * full_scale_fc / 255
    await chip.cycles(2)

    sf = [0.0] * len(pixels)
    buf = [0.0] * len(pixels)
    sf_ports = [chip.array.sf_out[ch] for ch in range(chip.n_ch)]
    buf_ports = [chip.array.buf_out[ch] for ch in range(chip.n_ch)]
    samples = 0
    dut._log.info("Starting frame readout at 100 kpix/s/channel")
    await chip.start_frame()

    for local_col in range(COLS_PER_CH):
        for y in range(height):

            # Wait for the next rising strobe
            while True:
                await with_timeout(ValueChange(dut.bidir_PAD), 30, "us")
                if chip.strobe:
                    break

            # Sample at the falling clock edge, as before
            await FallingEdge(dut.clk_PAD)

            expected = local_col * (height + 1) + y + 1
            tick = chip.tick_index()
            assert tick == expected, f"Tick {tick}, expected {expected}"

            for ch in range(chip.n_ch):
                x = ch * COLS_PER_CH + local_col
                i = y * width + x

                sf[i] = float(sf_ports[ch].value)
                buf[i] = float(buf_ports[ch].value)

                assert isfinite(sf[i]) and isfinite(buf[i]), (
                    f"Invalid voltage at ({x}, {y})"
                )

            samples += 1

        progress = 100 * (local_col + 1) / COLS_PER_CH
        dut._log.info(
            f"Readout: {progress:5.1f}% | "
            f"{samples * chip.n_ch:5d}/{width * height} pixels"
        )

    await chip.cycles(1)

    assert samples == height * COLS_PER_CH
    assert not chip.scanning, "Frame did not end"

    out = Path(__file__).resolve().parent / "sim_build"
    out.mkdir(exist_ok=True)
    with (out / "crocodile.csv").open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(["x", "y", "charge_fC", "sf_V", "buf_V"])
        for i, level in enumerate(pixels):
            writer.writerow([i % width, i // width, level * full_scale_fc / 255, sf[i], buf[i]])

    # Global contrast scaling preserves channel differences. Both images use
    # measured voltages only. SF falls with charge, the inverting buffer rises.
    mean = sum(pixels) / len(pixels)
    variance = sum((p - mean) ** 2 for p in pixels)
    assert variance > 0
    scores = {}
    for name, volts, polarity in (("sf", sf, -1), ("buf", buf, 1)):
        lo, hi = min(volts), max(volts)
        assert hi > lo, f"{name} output is constant at {lo} V"
        gray = bytes(round(255 * ((v - lo) if polarity > 0 else (hi - v)) / (hi - lo))
                     for v in volts)
        Image.frombytes("L", (width, height), gray).save(out / f"crocodile_{name}.png")
        avg = sum(volts) / len(volts)
        cov = sum((p - mean) * (v - avg) for p, v in zip(pixels, volts))
        scores[name] = polarity * cov / sqrt(variance * sum((v - avg)**2 for v in volts))
        dut._log.info(f"{name}: {lo:.6f} to {hi:.6f} V, correlation {scores[name]:.5f}")
    # Image integrity smoke test, not a calibrated analog specification.
    assert min(scores.values()) > 0.95, f"Poor image correlation: {scores}"

def chip_top_runner():
    proj_path = Path(__file__).resolve().parent

    sources = []
    defines = {f"SLOT_{slot.upper()}": True}
    includes = [proj_path / "../src/"]

    # Set the LibreLane PDK/SCL/PAD defines
    defines[f"PDK_{pdk.replace('-','_')}"] = True
    defines[f"SCL_{scl}"] = True
    defines[f"PAD_{pad}"] = True
    defines[f"SRAM_{sram}"] = True
    

    if gl:
        # SCL models
        sources.append(Path(pdk_root) / pdk / "libs.ref" / scl / "verilog" / f"{scl}.v")
        if scl != "gf180mcu_as_sc_mcu7t3v3":
            sources.append(Path(pdk_root) / pdk / "libs.ref" / scl / "verilog" / "primitives.v")

        # We use the powered netlist
        sources.append(proj_path / f"build_gl_probed.pnl.v")
        
        sources.append(proj_path / "../openschnapp/build/src/ip_pixel_array.v")
        defines.update({"FUNCTIONAL": True, "USE_POWER_PINS": True})
    else:
        sources.append(proj_path / "../src/chip_top.sv")
        sources.append(proj_path / "../src/chip_core.sv")
        sources.append(proj_path / "../src/cis_ctrl/cis_ctrl.sv")
        sources.append(proj_path / "../src/cis_ctrl/sequencer.sv")
        sources.append(proj_path / "../src/cis_ctrl/dwell_tick.sv")
        sources.append(proj_path / "../src/cis_ctrl/cis_outbuf.sv")
        sources.append(proj_path / "../gf180mcu/gf180mcuD/libs.ref/gf180mcu_as_sc_mcu7t3v3/verilog/gf180mcu_as_sc_mcu7t3v3.v")
        defines["RNM"] = True

    sources += [
        # Blackbox macros (needed for RTL and GL)
        proj_path / "../openschnapp/build/rnm/ip_pixel_array.rnm.sv",
        proj_path / "../routing/src/analog_shim.v",

        # Patched IO pad models
        proj_path / "sim_build" / f"{pad}.v",
        # Path(pdk_root) / pdk / f"libs.ref/{pad}/verilog/{pad}.v",

        # Custom IP
        proj_path / "../ip/gf180mcu_ws_ip__logo/vh/gf180mcu_ws_ip__logo.v",
        proj_path / "../ip/gf180mcu_ws_ip__marker/vh/gf180mcu_ws_ip__marker.v",
        proj_path / "../ip/gf180mcu_ws_ip__qrcode_id/vh/gf180mcu_ws_ip__qrcode_id.v",
        proj_path / "../ip/gf180mcu_ws_ip__shuttle_id/vh/gf180mcu_ws_ip__shuttle_id.v",
        proj_path / "../ip/gf180mcu_ws_ip__project_id/vh/gf180mcu_ws_ip__project_id.v"
    ]

    build_args = []

    if sim == "icarus":
        # For debugging
        # build_args = ["-Winfloop", "-pfileline=1"]
        pass

    if sim == "verilator":
        build_args = [
            "--timing",
            "--trace", 
            "--trace-fst", 
            "--trace-structs", 
            "-Wno-fatal",
            "-Wno-TIMESCALEMOD",
            "-Wno-SPECIFYIGN",
            "-Wno-DEFOVERRIDE"
        ]

    runner = get_runner(sim)
    runner.build(
        sources=sources,
        hdl_toplevel=hdl_toplevel,
        defines=defines,
        always=True,
        includes=includes,
        build_args=build_args,
        waves=False,
    )

    plusargs = []

    results = runner.test(
        hdl_toplevel=hdl_toplevel,
        test_module="chip_top_tb",
        plusargs=plusargs,
        waves=False,
    )

    # cocotb itself exits 0 even if tests fail
    n_tests, n_fail = get_results(results)
    print(f"chip_top{' (GL)' if gl else ''}: {n_tests - n_fail}/{n_tests} passed")
    if n_fail:
        sys.exit(1)


if __name__ == "__main__":
    chip_top_runner()
