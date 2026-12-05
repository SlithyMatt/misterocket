// MiSTeRocket - loading a program over one that uses the NMI timer
//
// Program A (reload_a.asm) runs the NMI timer with a 5 us period. Program B
// (reload_b.asm), loaded over it, uses no NMI and sets no NMI vector, so it
// must never take one: not from the timer A left running, and not from a
// pulse the CPU saw while it was held in reset during the download. Checks
// that A takes NMIs, then that B takes none (no read of the NMI vector at
// $FFFC), runs, and finds the timer stopped.
// From the sim directory:
//   make reload

`timescale 1ns/1ps

module tb_reload;

harness h();

// Reads of the NMI vector by the CPU
integer vec_reads = 0;
always @(posedge h.clk)
	if (h.dut.cpu_en && h.dut.cpu_rd && h.dut.cpu_a == 16'hFFFC && h.running) vec_reads = vec_reads + 1;

task load(input [8*32-1:0] name, input integer pad);
	integer fd, size, i;
	begin
		for (i = 0; i < 4096; i = i + 1) h.file[i] = 8'h00;
		fd = $fopen(name, "rb");
		if (fd == 0) begin
			$display("FAIL: can't open %0s", name);
			$finish;
		end
		size = $fread(h.file, fd);
		$fclose(fd);
		// A longer download (the rest is zeros), so that the timer expires
		// many times while it runs, as it does loading a real program
		h.download(pad);
		wait (h.running);
	end
endtask

integer a_reads;

initial begin
	repeat (20) @(posedge h.clk);
	h.reset <= 1'b0;

	$display("--- program A: the NMI timer, every 5 us");
	load("build/reload_a.R88", 64);
	repeat (10000) @(posedge h.clk);		// 100 us
	a_reads = vec_reads;
	$display("A took %0d NMIs", a_reads);
	h.check("A takes NMIs", a_reads > 10, 1);

	$display("--- program B, loaded over it");
	vec_reads = 0;
	load("build/reload_b.R88", 4096);
	repeat (10000) @(posedge h.clk);
	$display("B took %0d NMIs", vec_reads);
	h.check("B takes no NMI", vec_reads, 0);
	h.check("B runs", h.chip.peek(25'h1F00), 8'h5A);
	h.check("the NMI timer is stopped", h.dut.nmi_run, 0);

	h.report;
end

endmodule
