`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 25.11.2026 17:03:54
// Design Name: 
// Module Name: requant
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


module requant#(
    parameter int ACC_W  = 48,
    parameter int ACT_W  =  16,
    parameter int SHIFT  = 15,
    parameter int RELU   = 1 )
    (input  logic signed [ACC_W-1:0] acc,
    output logic signed [ACT_W-1:0] y
    );
    
    localparam logic signed[ACC_W-1:0] HALF = 1<<<(SHIFT-1);
    localparam logic signed[ACT_W-1:0] MAX = (1<<<(ACT_W-1))-1;
    localparam logic signed[ACT_W-1:0] MIN = -(1<<<(ACT_W-1));
    
    logic signed [ACC_W-1:0] r;
    logic signed [ACT_W-1:0] y_sat;
  
    assign r  = (acc + HALF) >>> SHIFT;
    
    always_comb begin
        y_sat = r;
        if (r > MAX)  
         y_sat = MAX;
         else if (r < MIN)
         y_sat = MIN;
    end  
                
    assign y = (RELU != 0 && y_sat < 0) ? '0 : y_sat;
   
endmodule
