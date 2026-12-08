// CMOS image sensor scan controller, parametric
// Target: GF180MCU, LibreLane
//
// The array is N_COLS physical columns wide, split column-wise into
// N_CH = N_COLS / COLS_PER_CH virtual detectors, each with its own video
// output. All virtual detectors are scanned in parallel, so only
// COLS_PER_CH column selects are independent; they are repeated N_CH times.
//
// Flat column index = ch * COLS_PER_CH + col,  ch = 0..N_CH-1
//
// pix_rst_i  : ASYNCHRONOUS pixel reset, purely combinational to pix_rst_o
// pix_rst_o  : N_COLS bits, same polarity as pix_rst_i
// cnt_rst_i  : synchronous, active high. Row/column -> 0. Does NOT touch pix_rst
// row_adv_i  : synchronous. +1 row per rising clk_i edge while high,
//              N_ROWS-1 -> 0
// col_adv_i  : synchronous. +1 column per rising clk_i edge while high,
//              COLS_PER_CH-1 -> 0
// row_sel_o  : registered one-hot row select, N_ROWS bits
// col_sel_o  : registered one-hot column select (COLS_PER_CH wide),
//              replicated N_CH times -> N_COLS bits
//
// No explicit driver cells: output loads are given to the flow, which does
// the buffering (repair_design).
//
// All synchronous inputs must meet setup/hold to clk_i (no synchronizers here).
// State is undefined after power-up: assert cnt_rst_i for >= 1 clock.
 
`default_nettype none
 
module cis_ctrl #(
    parameter integer N_ROWS      = 192,
    parameter integer N_COLS      = 256,   // N: physical columns, total
    parameter integer COLS_PER_CH = 32     // M: independent columns per virtual detector
) (
    input  wire              clk_i,
    input  wire              pix_rst_i,
    input  wire              cnt_rst_i,
    input  wire              row_adv_i,
    input  wire              col_adv_i,
 
    output wire [N_COLS-1:0] pix_rst_o,
    output wire [N_ROWS-1:0] row_sel_o,
    output wire [N_COLS-1:0] col_sel_o
);
    localparam integer N_CH  = N_COLS / COLS_PER_CH;
    localparam integer ROW_W = (N_ROWS      > 1) ? $clog2(N_ROWS)      : 1;
    localparam integer COL_W = (COLS_PER_CH > 1) ? $clog2(COLS_PER_CH) : 1;
    localparam [ROW_W-1:0] LAST_ROW = N_ROWS - 1;
    localparam [COL_W-1:0] LAST_COL = COLS_PER_CH - 1;
 
    // Elaboration-time check: instantiating an undefined module aborts
    // synthesis/simulation if N_COLS is not a multiple of COLS_PER_CH.
    generate
        if (N_COLS % COLS_PER_CH != 0) begin : g_param_err
            ERROR_N_COLS_not_multiple_of_COLS_PER_CH u_err ();
        end
    endgenerate
 
    // ------------------------------------------------------------ counters
    reg [ROW_W-1:0] row_q;
    reg [COL_W-1:0] col_q;
 
    wire [ROW_W-1:0] row_next = cnt_rst_i            ? {ROW_W{1'b0}} :
                                !row_adv_i           ? row_q :
                                (row_q >= LAST_ROW)  ? {ROW_W{1'b0}} :
                                                       row_q + 1'b1;
 
    wire [COL_W-1:0] col_next = cnt_rst_i            ? {COL_W{1'b0}} :
                                !col_adv_i           ? col_q :
                                (col_q >= LAST_COL)  ? {COL_W{1'b0}} :
                                                       col_q + 1'b1;
 
    always @(posedge clk_i) begin
        row_q <= row_next;
        col_q <= col_next;
    end
 
    // ------------------------------------------- registered one-hot decode
    // Decoding the NEXT count into flip-flops gives glitch-free selects with
    // no extra cycle of latency relative to the counters.
    reg [N_ROWS-1:0]      row_sel_q;
    reg [COLS_PER_CH-1:0] col_sel_q;
    integer r, c;
 
    always @(posedge clk_i) begin
        for (r = 0; r < N_ROWS; r = r + 1)
            row_sel_q[r] <= (row_next == r);
        for (c = 0; c < COLS_PER_CH; c = c + 1)
            col_sel_q[c] <= (col_next == c);
    end
 
    // ------------------------------------------------------------- outputs
    assign row_sel_o = row_sel_q;
    assign col_sel_o = {N_CH{col_sel_q}};     // [ch*M + c] = col_sel_q[c]
    assign pix_rst_o = {N_COLS{pix_rst_i}};
endmodule
 
`default_nettype wire