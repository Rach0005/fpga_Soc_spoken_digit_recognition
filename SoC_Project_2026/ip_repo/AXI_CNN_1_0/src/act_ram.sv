`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 02.12.2026 16:33:26
// Design Name: 
// Module Name: act_ram
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module act_ram#(
    parameter int DEPTH = 4800,
    parameter int ACT_W = 16,
    parameter int AW    = (DEPTH > 1) ? $clog2(DEPTH) : 1)
   (input logic clk,
    input logic we,
    input logic [AW-1:0] waddr,
    input logic signed [ACT_W-1:0] wdata,
    input logic [AW-1:0] raddr,
    output logic signed [ACT_W-1:0] rdata  
    );
    
    
    (* ram_style = "block" *) logic signed [ACT_W-1:0] mem [0:DEPTH-1];
    
    always_ff@(posedge clk ) begin
        if (we) begin 
            mem[waddr] <= wdata;        
        end 
    end

    always_ff @(posedge clk) begin
        rdata    <= mem[raddr];
    end
       
endmodule
