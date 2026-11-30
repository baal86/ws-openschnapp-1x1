(* blackbox *)
module ip_pixel_column_w (
    `ifdef USE_POWER_PINS
        inout  wire vdd,
        inout  wire vss,
    `endif
    input  wire        sf_out,
    output wire        buf_out,
    input  wire [31:0] col_reset,
    input  wire [31:0] col_read
);

endmodule
