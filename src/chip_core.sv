// SPDX-FileCopyrightText: © 2025 XXX Authors
// SPDX-License-Identifier: Apache-2.0

`default_nettype none

module chip_core #(
    parameter NUM_INPUT_PADS,
    parameter NUM_BIDIR_PADS,
    parameter NUM_ANALOG_PADS
)(
    `ifdef USE_POWER_PINS
    inout wire VDD,
    inout wire VSS,
    `endif

    input wire clk,
    input wire rst_n,

    input  wire [NUM_INPUT_PADS-1:0] input_in,
    output wire [NUM_INPUT_PADS-1:0] input_pu,
    output wire [NUM_INPUT_PADS-1:0] input_pd,

    input  wire [NUM_BIDIR_PADS-1:0] bidir_in,
    output wire [NUM_BIDIR_PADS-1:0] bidir_out,
    output wire [NUM_BIDIR_PADS-1:0] bidir_oe,
    output wire [NUM_BIDIR_PADS-1:0] bidir_cs,
    output wire [NUM_BIDIR_PADS-1:0] bidir_sl,
    output wire [NUM_BIDIR_PADS-1:0] bidir_ie,
    output wire [NUM_BIDIR_PADS-1:0] bidir_pu,
    output wire [NUM_BIDIR_PADS-1:0] bidir_pd,

    inout wire [NUM_ANALOG_PADS-1:0] analog
);

    // Disable pull-up and pull-down for inputs.
    assign input_pu = '0;
    assign input_pd = '0;

    // Configure bidirectional pads as outputs.
    assign bidir_oe = '1;
    assign bidir_cs = '0;
    assign bidir_sl = '0;
    assign bidir_ie = ~bidir_oe;
    assign bidir_pu = '0;
    assign bidir_pd = '0;

    logic _unused;
    assign _unused = &bidir_in;

    logic [NUM_BIDIR_PADS-1:0] count;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count <= '0;
        end else if (&input_in) begin
            count <= count + 1'b1;
        end
    end

    assign bidir_out = count;

    wire pixel_read;

    wire [159:0] row_sel;

    wire [31:0]  col_sel0;
    wire [31:0]  col_sel1;
    wire [31:0]  col_sel2;
    wire [31:0]  col_sel3;
    wire [31:0]  col_sel4;
    wire [31:0]  col_sel5;
    wire [31:0]  col_sel6;
    wire [31:0]  col_sel7;

    wire [31:0]  pix_rst0;
    wire [31:0]  pix_rst1;
    wire [31:0]  pix_rst2;
    wire [31:0]  pix_rst3;
    wire [31:0]  pix_rst4;
    wire [31:0]  pix_rst5;
    wire [31:0]  pix_rst6;
    wire [31:0]  pix_rst7;

    (* keep *)
    ip_pixel_column_w u_pixel_c1 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[0]),
        .buf_out(analog[1]),
        .col_read(col_sel0),
        .col_reset(pix_rst0)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c2 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[2]),
        .buf_out(analog[3]),
        .col_read(col_sel1),
        .col_reset(pix_rst1)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c3 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[4]),
        .buf_out(analog[5]),
        .col_read(col_sel2),
        .col_reset(pix_rst2)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c4 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[6]),
        .buf_out(analog[7]),
        .col_read(col_sel3),
        .col_reset(pix_rst3)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c5 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[8]),
        .buf_out(analog[9]),
        .col_read(col_sel4),
        .col_reset(pix_rst4)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c6 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[10]),
        .buf_out(analog[11]),
        .col_read(col_sel5),
        .col_reset(pix_rst5)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c7 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[12]),
        .buf_out(analog[13]),
        .col_read(col_sel6),
        .col_reset(pix_rst6)
    );

    (* keep *)
    ip_pixel_column_w u_pixel_c8 (
        `ifdef USE_POWER_PINS
            .vdd     (VDD),
            .vss     (VSS),
        `endif
        .sf_out(analog[14]),
        .buf_out(analog[15]),
        .col_read(col_sel7),
        .col_reset(pix_rst7)
    );

    (* keep *)
    cis_ctrl ctrl (
        .clk_i     (clk),
        .pix_rst_i (input_in[0]),
        .cnt_rst_i (input_in[1]),
        .row_adv_i (input_in[2]),
        .col_adv_i (input_in[3]),
        .row_sel_o (row_sel),

        .col_sel0_o (col_sel0),
        .col_sel1_o (col_sel1),
        .col_sel2_o (col_sel2),
        .col_sel3_o (col_sel3),
        .col_sel4_o (col_sel4),
        .col_sel5_o (col_sel5),
        .col_sel6_o (col_sel6),
        .col_sel7_o (col_sel7),

        .pix_rst0_o (pix_rst0),
        .pix_rst1_o (pix_rst1),
        .pix_rst2_o (pix_rst2),
        .pix_rst3_o (pix_rst3),
        .pix_rst4_o (pix_rst4),
        .pix_rst5_o (pix_rst5),
        .pix_rst6_o (pix_rst6),
        .pix_rst7_o (pix_rst7)
    );

    (* keep *)
    analog_routing u_route (
    );

endmodule

`default_nettype wire