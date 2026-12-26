// RTL picture test only. The digital pad blackboxes cannot carry real voltages.
`timescale 1ns/1ps
module ip_pixel_array (
    input wire [255:0] col_reset, col_select,
    input wire [191:0] row_select,
    inout wire [3:0] sf_out, buf_out
);
    real raw_v[4], buffered_v[4];
    ip_pixel_array_rnm model(.row_select, .col_select, .col_reset,
                             .sf_out(raw_v), .buf_out(buffered_v));

    // Bridge the task and real arrays to ordinary packed cocotb handles.
    bit expose;
    logic [7:0] scene[192*256];
    initial $readmemh("scene.hex", scene);
    always @(posedge expose)
        for (int p = 0; p < 192*256; p++)
            model.inject_fc(p/256, p%256, 25.0 * real'(scene[p]) / 255.0);

    // chip_core analog pad order, in microvolts (numerical transport only).
    wire [255:0] pads_uv;
    for (genvar k = 0; k < 4; k++) begin
        assign pads_uv[64*k    +: 32] = int'(raw_v[k] * 1e6);
        assign pads_uv[64*k+32 +: 32] = int'(buffered_v[k] * 1e6);
    end
endmodule

// Drive the top's inouts from explicit host inputs. Verilator can otherwise
// fold undriven bits of input_PAD to zero before cocotb starts.
module picture_top (
    input wire clk_PAD, rst_n_PAD,
    input wire [4:0] input_PAD,
    output wire [36:0] bidir_PAD
);
    wire [4:0] inputs = input_PAD;
    wire [36:0] outputs;
    wire [11:0] analog;
    wire clock_pin = clk_PAD, reset_pin = rst_n_PAD;
    chip_top chip(.clk_PAD(clock_pin), .rst_n_PAD(reset_pin), .input_PAD(inputs),
                  .bidir_PAD(outputs), .analog_PAD(analog));
    assign bidir_PAD = outputs;
endmodule
