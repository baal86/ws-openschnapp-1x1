"""Nominal, noise-free dark/signal scan through chip_top."""
from math import sqrt
from pathlib import Path

import cocotb
from cocotb.triggers import Timer
from PIL import Image, ImageDraw
import yaml

from chip_top_tb import Chip, COLS_PER_CH, IN_FRAME_START, IN_PIX_RST, chip_top_runner

HERE = Path(__file__).resolve().parent
SCENE = Image.open(HERE / "chelsea.png")


async def capture(chip):
    """Return interleaved raw and buffered volts in logical image order."""
    pixels = [None] * (chip.n_rows * chip.n_cols)
    await chip.start_frame()
    chip.set_input(IN_FRAME_START, 0)
    for tick in range(chip.frame_ticks):
        col, slot = divmod(tick, chip.n_rows + 1)
        assert chip.tick_index() == tick
        assert not chip.strobe
        # start_frame returns on a falling edge, halfway into dwell cycle 1.
        await chip.cycles(2)
        assert not chip.strobe
        await cocotb.triggers.RisingEdge(chip.dut.clk_PAD)
        await Timer(25, "ns")
        assert chip.strobe == bool(slot), (col, slot)
        if slot:
            # Midpoints of 15 x 50 ns bins from 7.5 to 8.25 us.
            sums = [0] * 8
            for _ in range(15):
                taps = int(chip.array.pads_uv.value)
                for pad in range(8):
                    sums[pad] += (taps >> (32 * pad)) & 0xffffffff
                await Timer(50, "ns")
            for k in range(4):
                x = k * COLS_PER_CH + col
                pixels[(slot - 1) * chip.n_cols + x] = (
                    sums[2*k] / 15e6, sums[2*k+1] / 15e6)
        await chip.cycles(2)
    chip.check_idle()
    return pixels


@cocotb.test(timeout_time=260, timeout_unit="ms")
async def picture(dut):
    chip = Chip(dut, dut.chip.i_chip_core)
    assert SCENE.size == (chip.n_cols, chip.n_rows)
    await chip.start_up(period_ns=2500)
    chip.set_dwell(1)
    chip.set_input(IN_PIX_RST, 1)
    await chip.cycles(4)
    assert chip.col_reset() == (1 << chip.n_cols) - 1
    chip.set_input(IN_PIX_RST, 0)
    dark = await capture(chip)
    chip.array.expose.value = 1
    await chip.cycles()
    chip.array.expose.value = 0
    signal = await capture(chip)

    # Invert the calibrated drop = a*q - b*q² on its low-charge branch.
    analog = HERE.parent / "openschnapp"
    config = yaml.safe_load((analog / "build/config.resolved.yaml").read_text())
    family = analog / "technologies" / config["technology"] / config["family"]
    fit = yaml.safe_load((family / "rnm.yaml").read_text())
    sf = fit["sf_out"]["parameters"]
    a, b = sf["drop_v_per_fc"], sf["curvature_v_per_fc2"]
    gain = fit["buf_out"]["parameters"]["differential_gain_v_per_v"]
    comparison = Image.new("L", (3 * chip.n_cols, chip.n_rows + 24), 255)
    for i, title in enumerate(("Chelsea / input", "Raw CDS", "Buffered CDS")):
        image = SCENE
        if i:
            gray = []
            for (r0, v0), (r1, v1) in zip(dark, signal):
                drop = r0 - r1 if i == 1 else (v1 - v0) / gain
                q = 2 * drop / (a + sqrt(a*a - 4*b*drop))
                gray.append(round(q * 255 / 25))
            assert bytes(gray) == SCENE.tobytes(), title
            image = Image.frombytes("L", SCENE.size, bytes(gray))
        comparison.paste(image, (i * chip.n_cols, 24))
        ImageDraw.Draw(comparison).text((i * chip.n_cols + 6, 5), title, fill=0)
    comparison.save("comparison.png")
    dut._log.info("Both paths matched all %d pixels", len(signal))


if __name__ == "__main__":
    build = HERE / "sim_build/picture"
    build.mkdir(parents=True, exist_ok=True)
    (build / "scene.hex").write_text(SCENE.tobytes().hex(" "))
    chip_top_runner(picture=True)
