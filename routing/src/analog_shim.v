`ifndef LVS
(* blackbox *)
`endif
module analog_shim (
	inout wire pad,
	inout wire route
);

`ifdef LVS
    assign pad = route;
    assign route = pad;
`endif

endmodule
