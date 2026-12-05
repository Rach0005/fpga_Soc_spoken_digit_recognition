`timescale 1ns / 1ps
`include "cnn_params.vh"
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 02.12.2026 17:36:19
// Design Name: 
// Module Name: cnn_top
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


module cnn_top(
    input logic clk,
    input logic rstn,
    input logic start,
    output logic busy,
    output logic done,
    
    // signaux de la RAM des entrées du cnn
    input logic in_we,
    input logic [10:0] in_addr,
    input logic signed [15:0] in_data,
    
    // la prediction
    input logic [3:0] out_addr, 
    output logic signed [15:0] out_data    
    );
    
    localparam int DEPTHS [6] = '{1220, 4800, 2400, 896, 64, 12};
    localparam int AWS    [6] = '{11, 13, 12, 10, 6, 4};
    
    //signaux pour les ram int
    logic ram_we [6];
    logic [12:0] ram_waddr [6];   // 13 bits = la plus grande (RAM de 4800)
    logic signed [15:0] ram_wdata [6];
    logic [12:0] ram_raddr [6];
    logic signed [15:0] ram_rdata [6];
   
   //signaux pour le cnn_ctrl
   logic [4:0] layer_start, layer_done; 
    
    
    //Instantiation de 6 RAM
    genvar i;
    generate
      for (i = 0; i < 6; i++) begin : g_ram          // le nom du bloc est obligatoire
        act_ram #(.DEPTH(DEPTHS[i])) u_ram (
          .clk (clk),
          .we (ram_we[i]),
          .waddr(ram_waddr[i][AWS[i]-1:0]),
          .wdata(ram_wdata[i]),
          .raddr(ram_raddr[i][AWS[i]-1:0]),
          .rdata(ram_rdata[i])
        );
      end
    endgenerate  
    
    assign ram_we[0] = in_we;
    assign ram_waddr[0] = in_addr;
    assign ram_wdata[0] = in_data;
    
    //cnn_ctrl
    cnn_ctrl ctrl_module (
    .clk(clk), .rstn(rstn), .start(start), .layer_done(layer_done), .layer_start(layer_start), 
    .busy(busy), .cnn_done(done));
    
    cnn_layer #(
        .IS_CONV(`L0_IS_CONV), .IN_H(`L0_IN_H), .IN_W(`L0_IN_W), .IN_C(`L0_IN_C),
        .OUT_H(`L0_OUT_H), .OUT_W(`L0_OUT_W), .OUT_C(`L0_OUT_C),
        .RELU(`L0_RELU), .POOL(`L0_POOL), .SHIFT(`L0_SHIFT),
        .ACT_W(`ACT_W), .W_W(`W_W), .B_W(`B_W), .ACC_W(`ACC_W),
        .W_FILE("weights_L0.mem"),
        .B_FILE("bias_L0.mem")
    ) u_L0 (
        .clk(clk), .rstn(rstn), .start(layer_start[0]), .in_data(ram_rdata[0]), .done(layer_done[0]),
        .in_addr(ram_raddr[0]), .out_we(ram_we[1]), .out_addr(ram_waddr[1]), .out_data(ram_wdata[1])
    );
    
    cnn_layer #(
        .IS_CONV(`L1_IS_CONV), .IN_H(`L1_IN_H), .IN_W(`L1_IN_W), .IN_C(`L1_IN_C),
        .OUT_H(`L1_OUT_H), .OUT_W(`L1_OUT_W), .OUT_C(`L1_OUT_C),
        .RELU(`L1_RELU), .POOL(`L1_POOL), .SHIFT(`L1_SHIFT),
        .ACT_W(`ACT_W), .W_W(`W_W), .B_W(`B_W), .ACC_W(`ACC_W),
        .W_FILE("weights_L1.mem"),
        .B_FILE("bias_L1.mem")
    ) u_L1 (
        .clk(clk), .rstn(rstn), .start(layer_start[1]), .in_data(ram_rdata[1]), .done(layer_done[1]),
        .in_addr(ram_raddr[1]), .out_we(ram_we[2]), .out_addr(ram_waddr[2]), .out_data(ram_wdata[2])
    );
    
    cnn_layer #(
        .IS_CONV(`L2_IS_CONV), .IN_H(`L2_IN_H), .IN_W(`L2_IN_W), .IN_C(`L2_IN_C),
        .OUT_H(`L2_OUT_H), .OUT_W(`L2_OUT_W), .OUT_C(`L2_OUT_C),
        .RELU(`L2_RELU), .POOL(`L2_POOL), .SHIFT(`L2_SHIFT),
        .ACT_W(`ACT_W), .W_W(`W_W), .B_W(`B_W), .ACC_W(`ACC_W),
        .W_FILE("weights_L2.mem"),
        .B_FILE("bias_L2.mem")
    ) u_L2 (
        .clk(clk), .rstn(rstn), .start(layer_start[2]), .in_data(ram_rdata[2]), .done(layer_done[2]),
        .in_addr(ram_raddr[2]), .out_we(ram_we[3]), .out_addr(ram_waddr[3]), .out_data(ram_wdata[3])
    );
    
    cnn_layer #(
        .IS_CONV(`L3_IS_CONV), .IN_H(`L3_IN_H), .IN_W(`L3_IN_W), .IN_C(`L3_IN_C),
        .OUT_H(`L3_OUT_H), .OUT_W(`L3_OUT_W), .OUT_C(`L3_OUT_C),
        .RELU(`L3_RELU), .POOL(`L3_POOL), .SHIFT(`L3_SHIFT),
        .ACT_W(`ACT_W), .W_W(`W_W), .B_W(`B_W), .ACC_W(`ACC_W),
        .W_FILE("weights_L3.mem"),
        .B_FILE("bias_L3.mem")
    ) u_L3 (
        .clk(clk), .rstn(rstn), .start(layer_start[3]), .in_data(ram_rdata[3]), .done(layer_done[3]),
        .in_addr(ram_raddr[3]), .out_we(ram_we[4]), .out_addr(ram_waddr[4]), .out_data(ram_wdata[4])
    );

    cnn_layer #(
        .IS_CONV(`L4_IS_CONV), .IN_H(`L4_IN_H), .IN_W(`L4_IN_W), .IN_C(`L4_IN_C),
        .OUT_H(`L4_OUT_H), .OUT_W(`L4_OUT_W), .OUT_C(`L4_OUT_C),
        .RELU(`L4_RELU), .POOL(`L4_POOL), .SHIFT(`L4_SHIFT),
        .ACT_W(`ACT_W), .W_W(`W_W), .B_W(`B_W), .ACC_W(`ACC_W),
        .W_FILE("weights_L4.mem"),
        .B_FILE("bias_L4.mem")
    ) u_4 (
        .clk(clk), .rstn(rstn), .start(layer_start[4]), .in_data(ram_rdata[4]), .done(layer_done[4]),
        .in_addr(ram_raddr[4]), .out_we(ram_we[5]), .out_addr(ram_waddr[5]), .out_data(ram_wdata[5])
    );    
    
    assign ram_raddr[5] = 13'(out_addr);
    assign out_data = ram_rdata[5];  
    
endmodule
