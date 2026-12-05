`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 02.12.2026 16:51:58
// Design Name: 
// Module Name: cnn_ctrl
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


module cnn_ctrl(
    input logic clk,
    input logic rstn,
    input logic start,
    input logic [4:0] layer_done,
    output logic [4:0] layer_start,
    output logic busy,
    output logic cnn_done
    );
    
    
    typedef enum logic [1:0] {
        IDLE,
        RUN
    } state_t;
    state_t state;
    
    int layer;
    logic [4:0] layer_done_s;
    
    assign layer_done_s = layer_done >> layer;
    
    
    
    always_ff @(posedge clk or negedge rstn) begin
        if (!rstn) begin
            layer_start <= '0;
            busy <= 0;
            cnn_done <= 0;
            layer <= 0;
            state <= IDLE;
        end else begin
            unique case (state) 
                IDLE : begin
                    layer_start <= '0;
                    busy <= 0;
                    cnn_done <= 0;  
                    layer <= 0;  
                    if (start) begin 
                        state <= RUN;
                        layer_start <= 5'b00001;     
                        busy <= 1;           
                    end              
                end 
                RUN : begin
                    busy <= 1;  
                    layer_start <= '0;
                    if (layer_done_s == 5'b00001) begin
                        if(layer == 4) begin
                            cnn_done <= 1;
                            busy <= 0;
                            state <= IDLE;
                        end else begin
                            layer_start <= 5'(1) << (layer + 1);
                            layer <= layer + 1; 
                        end
                    end              
                end 
                default : state <= IDLE;
            endcase;
        end 
    end
    
    
endmodule
