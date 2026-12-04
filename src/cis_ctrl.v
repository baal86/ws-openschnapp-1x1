// CMOS image sensor scan controller: 32 columns x 192 rows
// Target: GF180MCU, gf180mcu_fd_sc_mcu7t5v0, LibreLane
//
// pix_rst_i    : ASYNCHRONOUS pixel reset, combinational buffer tree
// pix_rstK_o   : K = 0..7, one 32-bit bus per destination block, one buffered
//                copy per column, same polarity as pix_rst_i
// cnt_rst_i    : synchronous, active high. Row/column -> 0. Does NOT touch pix_rst
// row_adv_i    : synchronous. +1 row per rising clk_i edge while high, 191 -> 0
// col_adv_i    : synchronous. +1 column per rising clk_i edge while high, 31 -> 0
// row_sel_o    : registered one-hot row select
// col_selK_o   : K = 0..7, one 32-bit bus per destination block, all eight carry
//                the same registered one-hot column select
//
// Every output bit has its own driver; no two output bits share a net.
//
// All synchronous inputs must meet setup/hold to clk_i (no synchronizers here).
// State is undefined after power-up: assert cnt_rst_i for >= 1 clock.

`default_nettype none

module cis_ctrl (
    input  wire         clk_i,
    input  wire         pix_rst_i,
    input  wire         cnt_rst_i,
    input  wire         row_adv_i,
    input  wire         col_adv_i,

    output wire [31:0]  pix_rst0_o,
    output wire [31:0]  pix_rst1_o,
    output wire [31:0]  pix_rst2_o,
    output wire [31:0]  pix_rst3_o,
    output wire [31:0]  pix_rst4_o,
    output wire [31:0]  pix_rst5_o,
    output wire [31:0]  pix_rst6_o,
    output wire [31:0]  pix_rst7_o,

    output wire [191:0] row_sel_o,

    output wire [31:0]  col_sel0_o,
    output wire [31:0]  col_sel1_o,
    output wire [31:0]  col_sel2_o,
    output wire [31:0]  col_sel3_o,
    output wire [31:0]  col_sel4_o,
    output wire [31:0]  col_sel5_o,
    output wire [31:0]  col_sel6_o,
    output wire [31:0]  col_sel7_o
);
    localparam integer N_ROWS = 192;
    localparam integer N_COLS = 32;
    localparam integer N_BLK  = 8;      // fixed by the port list above
    localparam [7:0] LAST_ROW = 8'd191;
    localparam [4:0] LAST_COL = 5'd31;

    // ------------------------------------------------------------ counters
    reg [7:0] row_q;
    reg [4:0] col_q;

    wire [7:0] row_next = cnt_rst_i             ? 8'd0 :
                          !row_adv_i            ? row_q :
                          (row_q >= LAST_ROW)   ? 8'd0 : row_q + 8'd1;

    wire [4:0] col_next = cnt_rst_i             ? 5'd0 :
                          !col_adv_i            ? col_q :
                          (col_q >= LAST_COL)   ? 5'd0 : col_q + 5'd1;

    always @(posedge clk_i) begin
        row_q <= row_next;
        col_q <= col_next;
    end

    // ------------------------------------------- registered one-hot decode
    // Decoding the NEXT count into flip-flops gives glitch-free selects with
    // no extra cycle of latency relative to the counters.
    reg [N_ROWS-1:0] row_sel_q;
    reg [N_COLS-1:0] col_sel_q;
    integer r, c;

    always @(posedge clk_i) begin
        for (r = 0; r < N_ROWS; r = r + 1)
            row_sel_q[r] <= (row_next == r[7:0]);
        for (c = 0; c < N_COLS; c = c + 1)
            col_sel_q[c] <= (col_next == c[4:0]);
    end

    // ---------------------------------------------------- block port mapping
    // Flat index = block * 32 + column.
    wire [N_BLK*N_COLS-1:0] pix_rst_flat;
    wire [N_BLK*N_COLS-1:0] col_sel_flat;

    assign {pix_rst7_o, pix_rst6_o, pix_rst5_o, pix_rst4_o,
            pix_rst3_o, pix_rst2_o, pix_rst1_o, pix_rst0_o} = pix_rst_flat;

    assign {col_sel7_o, col_sel6_o, col_sel5_o, col_sel4_o,
            col_sel3_o, col_sel2_o, col_sel1_o, col_sel0_o} = col_sel_flat;

    // ------------------------------------------------------ pixel reset tree
    // input -> 1 root -> 8 blocks -> 4 groups per block -> 8 columns per group
    // Max fanout 8; every output has 4 cis_outbuf stages.
    localparam integer PIX_GRP   = 8;                   // columns per group
    localparam integer GRP_P_BLK = N_COLS / PIX_GRP;    // groups per block

    wire                       pix_rst_root;
    wire [N_BLK-1:0]           pix_rst_blk;
    wire [N_BLK*GRP_P_BLK-1:0] pix_rst_grp;

    cis_outbuf u_pix_root (.a(pix_rst_i), .y(pix_rst_root));

    // ---------------------------------------------------- column select tree
    // flip-flop -> 1 stem buffer per column -> 8 block outputs
    wire [N_COLS-1:0] col_sel_stem;

    genvar i;
    generate
        for (i = 0; i < N_BLK; i = i + 1) begin : g_pix_blk
            cis_outbuf u_buf (.a(pix_rst_root), .y(pix_rst_blk[i]));
        end
        for (i = 0; i < N_BLK*GRP_P_BLK; i = i + 1) begin : g_pix_grp
            cis_outbuf u_buf (.a(pix_rst_blk[i/GRP_P_BLK]), .y(pix_rst_grp[i]));
        end
        for (i = 0; i < N_BLK*N_COLS; i = i + 1) begin : g_pix
            cis_outbuf u_buf (.a(pix_rst_grp[i/PIX_GRP]), .y(pix_rst_flat[i]));
        end

        for (i = 0; i < N_COLS; i = i + 1) begin : g_col_stem
            cis_outbuf u_buf (.a(col_sel_q[i]), .y(col_sel_stem[i]));
        end
        for (i = 0; i < N_BLK*N_COLS; i = i + 1) begin : g_col
            cis_outbuf u_buf (.a(col_sel_stem[i % N_COLS]), .y(col_sel_flat[i]));
        end

        for (i = 0; i < N_ROWS; i = i + 1) begin : g_row
            cis_outbuf u_buf (.a(row_sel_q[i]), .y(row_sel_o[i]));
        end
    endgenerate
endmodule

// Two-stage tapered driver, non-inverting: buf_4 -> buf_20 (largest buffer).
// Input load 9.3 fF; buf_20 max load 4.75 pF (tt, 25 C, 5 V Liberty).
module cis_outbuf (
    input  wire a,
    output wire y
);
    (* keep *) wire obuf_mid;

    /* verilator lint_off PINMISSING */
    (* keep *) gf180mcu_as_sc_mcu7t3v3__buff_4  u_obuf_pre (.A(a),        .Y(obuf_mid));
    (* keep *) gf180mcu_as_sc_mcu7t3v3__buff_16 u_obuf_drv (.A(obuf_mid), .Y(y));
    /* verilator lint_on PINMISSING */
endmodule

`default_nettype wire
