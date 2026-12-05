// -----------------------------------------------------------------------------
// dsp.sv - Generic / Xilinx 7-series version (Vivado infers one DSP48E1)
//
// Same interface and same cycle behaviour as the Lattice pmi_dsp version:
//   rstn = 0             : P <= 0               (synchronous reset)
//   ce = 1, first_mac = 1: P <= C + A*B         (start: aligned bias + product)
//   ce = 1, first_mac = 0: P <= P + A*B         (accumulate)
//   ce = 0               : P holds its value
//
// A and B enter the multiplier combinationally and P is registered, exactly
// like the Lattice version (A_REG/B_REG = 0, registered output): no extra
// latency is added, so the controller FSM does not need to change.
// The sum wraps modulo 2^P_WIDTH, as the 32-bit Lattice accumulator did.
// -----------------------------------------------------------------------------

module dsp #(
    parameter int A_WIDTH = 16,
    parameter int B_WIDTH = 16,
    parameter int P_WIDTH = 32
)(
    input  logic                         clk,
    input  logic                         rstn,
    input  logic                         ce,
    input  logic                         first_mac,
    input  logic signed [A_WIDTH-1:0]    A,
    input  logic signed [B_WIDTH-1:0]    B,
    input  logic signed [P_WIDTH-1:0]    C,
    output logic signed [P_WIDTH-1:0]    P
);

    // Full-precision signed product, then sign-extended to the accumulator width.
    logic signed [A_WIDTH+B_WIDTH-1:0] product;
    logic signed [P_WIDTH-1:0]         product_ext;
    logic signed [P_WIDTH-1:0]         addend;

    assign product     = A * B;
    assign product_ext = P_WIDTH'(product);          // sign extension (signed cast)
    assign addend      = first_mac ? C : P;

    (* use_dsp = "yes" *)
    logic signed [P_WIDTH-1:0] p_reg;

    always_ff @(posedge clk) begin
        if (!rstn)
            p_reg <= '0;
        else if (ce)
            p_reg <= addend + product_ext;
    end

    assign P = p_reg;

endmodule