
`default_nettype none

module cis_ctrl #(
    parameter integer N_ROWS      = 192,
    parameter integer N_COLS      = 256,
    parameter integer COLS_PER_CH = 32
) (
    input  wire                  clk_i,
    input  wire                  pix_rst_i,
    input  wire                  cnt_rst_i,
    input  wire                  row_adv_i,
    input  wire                  col_adv_i,

    output wire [N_COLS-1:0]     pix_rst_o,
    output wire [N_ROWS-1:0]     row_sel_o,
    output wire [N_COLS-1:0]     col_sel_o
);

    // -------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------

    localparam integer N_CH  = N_COLS / COLS_PER_CH;

    localparam integer ROW_W =
        (N_ROWS > 1) ? $clog2(N_ROWS) : 1;

    localparam integer COL_W =
        (COLS_PER_CH > 1) ? $clog2(COLS_PER_CH) : 1;

    localparam integer PIX_GRP   = 8;
    localparam integer GRP_P_BLK = (COLS_PER_CH + PIX_GRP - 1) / PIX_GRP;

    localparam [ROW_W-1:0] LAST_ROW = ROW_W'(N_ROWS - 1);
    localparam [COL_W-1:0] LAST_COL = COL_W'(COLS_PER_CH - 1);

    // -------------------------------------------------------------
    // Parameter validation
    // -------------------------------------------------------------

    generate
        if ((N_COLS % COLS_PER_CH) != 0) begin : g_param_err
            ERROR_N_COLS_not_multiple_of_COLS_PER_CH u_err ();
        end
    endgenerate

    // -------------------------------------------------------------
    // Counters
    // -------------------------------------------------------------

    (* keep = "true" *) reg [ROW_W-1:0] row_q;
    (* keep = "true" *) reg [COL_W-1:0] col_q;

    wire [ROW_W-1:0] row_next =
        cnt_rst_i            ? {ROW_W{1'b0}} :
        !row_adv_i           ? row_q :
        (row_q >= LAST_ROW)  ? {ROW_W{1'b0}} :
                               row_q + 1'b1;

    wire [COL_W-1:0] col_next =
        cnt_rst_i            ? {COL_W{1'b0}} :
        !col_adv_i           ? col_q :
        (col_q >= LAST_COL)  ? {COL_W{1'b0}} :
                               col_q + 1'b1;

    always @(posedge clk_i) begin
        row_q <= row_next;
        col_q <= col_next;
    end

    // -------------------------------------------------------------
    // Registered one-hot decoders
    // -------------------------------------------------------------

    (* keep = "true" *) reg [N_ROWS-1:0] row_sel_q;
    (* keep = "true" *) reg [COLS_PER_CH-1:0] col_sel_q;

    integer r;
    integer c;

    always @(posedge clk_i) begin
        for (r = 0; r < N_ROWS; r = r + 1)
            row_sel_q[r] <= (row_next == ROW_W'(r));

        for (c = 0; c < COLS_PER_CH; c = c + 1)
            col_sel_q[c] <= (col_next == COL_W'(c));
    end

    // -------------------------------------------------------------
    // Pixel reset hierarchical distribution tree
    //
    // Input -> root -> channel blocks -> groups -> output columns
    //
    // Each group contains at most PIX_GRP outputs.
    // -------------------------------------------------------------

    (* keep = "true" *) wire pix_rst_root;

    (* keep = "true" *) wire [N_CH-1:0] pix_rst_blk;

    (* keep = "true" *)
    wire [N_CH*GRP_P_BLK-1:0] pix_rst_grp;

    cis_outbuf u_pix_root (
        .a(pix_rst_i),
        .y(pix_rst_root)
    );

    genvar i;

    generate

        // Root -> channel blocks
        for (i = 0; i < N_CH; i = i + 1) begin : g_pix_blk

            cis_outbuf u_buf (
                .a(pix_rst_root),
                .y(pix_rst_blk[i])
            );

        end

        // Channel blocks -> output groups
        for (i = 0; i < N_CH*GRP_P_BLK; i = i + 1) begin : g_pix_grp

            cis_outbuf u_buf (
                .a(pix_rst_blk[i/GRP_P_BLK]),
                .y(pix_rst_grp[i])
            );

        end

        // Output groups -> individual pixel reset outputs
        for (i = 0; i < N_COLS; i = i + 1) begin : g_pix

            cis_outbuf u_buf (
                .a(pix_rst_grp[(i/COLS_PER_CH)*GRP_P_BLK
                              + ((i % COLS_PER_CH)/PIX_GRP)]),
                .y(pix_rst_o[i])
            );

        end

    endgenerate

    // -------------------------------------------------------------
    // Column select distribution tree
    //
    // One stem buffer per virtual detector column.
    // One output buffer per physical column.
    //
    // col_sel_o[ch*COLS_PER_CH+c] = col_sel_q[c]
    // -------------------------------------------------------------

    (* keep = "true" *)
    wire [COLS_PER_CH-1:0] col_sel_stem;

    generate

        for (i = 0; i < COLS_PER_CH; i = i + 1) begin : g_col_stem

            cis_outbuf u_buf (
                .a(col_sel_q[i]),
                .y(col_sel_stem[i])
            );

        end

        for (i = 0; i < N_COLS; i = i + 1) begin : g_col

            cis_outbuf u_buf (
                .a(col_sel_stem[i % COLS_PER_CH]),
                .y(col_sel_o[i])
            );

        end

    endgenerate

    // -------------------------------------------------------------
    // Row select output drivers
    // -------------------------------------------------------------

    generate

        for (i = 0; i < N_ROWS; i = i + 1) begin : g_row

            cis_outbuf u_buf (
                .a(row_sel_q[i]),
                .y(row_sel_o[i])
            );

        end

    endgenerate

endmodule


// =============================================================
// GF180MCU AS 3.3V output driver
//
// Two-stage tapered driver:
//     buff_4 -> buff_16
//
// Both stages and intermediate net explicitly preserved.
// =============================================================

module cis_outbuf (
    input  wire a,
    output wire y
);

    (* keep = "true" *) wire obuf_mid;

    /* verilator lint_off PINMISSING */

    (* keep = "true" *)
    gf180mcu_as_sc_mcu7t3v3__buff_4 u_obuf_pre (
        .A(a),
        .Y(obuf_mid)
    );

    (* keep = "true" *)
    gf180mcu_as_sc_mcu7t3v3__buff_16 u_obuf_drv (
        .A(obuf_mid),
        .Y(y)
    );

    /* verilator lint_on PINMISSING */

endmodule

`default_nettype wire
