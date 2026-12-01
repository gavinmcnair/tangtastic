wire psg_req_r;
assign psg_req_r = (bus_addr[7:0] == 8'hA2 && bus_iorq_n == 0 && bus_m1_n == 1 && bus_rd_n == 0) ? 1 : 0;
wire psg_addr_w = (bus_addr[7:0] == 8'hA0 && bus_iorq_n == 0 && bus_m1_n == 1 && bus_wr_n == 0);
wire psg_data_w = (bus_addr[7:0] == 8'hA1 && bus_iorq_n == 0 && bus_m1_n == 1 && bus_wr_n == 0);
reg [3:0] psg_reg_sel = 4'd0;
reg       psg_sel_port2 = 1'b0;      // reg 15 bit 6: 0 = joystick port 1, 1 = port 2
always @(posedge clk_54m) begin
    if (psg_addr_w) psg_reg_sel <= cpu_dout[3:0];
    if (psg_data_w && psg_reg_sel == 4'd15) psg_sel_port2 <= cpu_dout[6];
end
// pad bits: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B. MSX: bit 0 up 1 down 2 left 3 right 4 trigger 1 5 trigger 2, active low
wire [7:0] psg_joy_pad = osd_status ? 8'h00 : (psg_sel_port2 ? joystick1 : joystick0);
wire [7:0] psg_joy_data = { 2'b11, ~psg_joy_pad[5], ~psg_joy_pad[4], ~psg_joy_pad[0], ~psg_joy_pad[1], ~psg_joy_pad[2], ~psg_joy_pad[3] };
