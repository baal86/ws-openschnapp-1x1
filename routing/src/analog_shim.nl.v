module analog_shim (
	inout wire pad,
	inout wire route
);

    assign pad = route;
    assign route = pad;

endmodule
