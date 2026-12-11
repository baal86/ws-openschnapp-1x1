`ifdef VERILATOR
(* blackbox *)
`endif
module analog_shim (
	inout wire pad,
	inout wire route
);

`ifndef VERILATOR
    assign pad = route;
    assign route = pad;
`endif

endmodule
