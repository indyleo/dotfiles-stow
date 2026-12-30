-- --- Second Monitor ---
hl.monitor({
	output = "HDMI-A-1",
	mode = "1920x1080@74.97300",
	position = "0x-1080",
	scale = 1,
	transform = 0,
})

-- --- Primary Monitor (UltraWide) ---
hl.monitor({
	output = "DP-1",
	mode = "2560x1080@120.00",
	position = "0x0",
	scale = 1,
	transform = 0,
})

-- --- Third Monitor ---
hl.monitor({
	output = "HDMI-A-4",
	mode = "1024x600@59.82100",
	position = "0x1080",
	scale = 1,
	transform = 2,
})

-- --- Virtual Monitor (WayVR) ---
hl.monitor({
	output = "VR",
	mode = "2560x1440@60",
	position = "5000x0",
	scale = 1,
	transform = 0,
})

-- --- Virtual Monitor (Sunshine Stream) ---
hl.monitor({
	output = "STREAM",
	mode = "1920x1080@60",
	position = "-5000x0",
	scale = 1,
	transform = 0,
})

-- --- Virtual Monitor (Overlay Stream) ---
hl.monitor({
	output = "OVERLAY",
	mode = "2560x1080@60",
	position = "-10000x0",
	scale = 1,
	transform = 0,
})
