const std = @import("std");
const Io = std.Io;
const rl = @import("raylib");
const filter = @import("filter.zig");
const colorize = @import("colorize.zig");

const F = filter.DerivativeFilter(f32);

pub fn main() !void {
    // Initialization
    const textureWidth = 512;
    const textureHeight = 512;
    const screenWidth = 1024;
    const screenHeight = 1024;
    const targetFPS = 30;
    const filterSigma: f32 = 5.0;
    const filterMixFactor: f32 = 0.85;
    const filterCapValue: f32 = 6.0;

    // Some randomness for the initial image
    const seed: u64 = 42;

    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    // 8-bit grayscale image that we use for continuously applying
    // the effect filter
    var imageArray: [textureHeight * textureWidth]u8 = undefined;
    for (0..textureHeight * textureWidth) |idx| {
        imageArray[idx] = rand.uintAtMost(u8, 255);
    }

    // color image representation that's calculated from the gray image
    // by applying a color gradient.
    var imageColorArray: [textureHeight * textureWidth * 3]u8 = undefined;

    // The effect filter instance
    var derivative_filter = try F.init(
        filterSigma,
        filterMixFactor,
        filterCapValue,
        textureWidth,
        textureHeight,
        std.heap.page_allocator);
    defer derivative_filter.deinit();

    // Setting up the texture that we display, requires an image because
    // that seems to be the easiest way to create a texture for our purpose
    // Note that we must use uncompressed 8bit rgb data here
    const colorImage: rl.Image = .{
        .data = @ptrCast(&imageColorArray),
        .format = rl.PixelFormat.uncompressed_r8g8b8,
        .height = textureHeight,
        .width = textureWidth,
        .mipmaps = 1
    };

    // Needs to be done before any texture loading
    rl.initWindow(screenWidth, screenHeight, "Random Gradient Effect Demo");
    defer rl.closeWindow();

    // Creating a texture from the image and setting a trilinear interpolation
    // so that we can use a smaller texture and smoothly scale it up to the application size
    const tex = rl.loadTextureFromImage(colorImage) catch return;
    defer rl.unloadTexture(tex);
    rl.setTextureFilter(tex, .trilinear);


    // We restrict the target FPS because otherwise the visualization would run too fast
    // and there is no good way to control the speed of the frame-by-frame changes done
    // by the filter
    rl.setTargetFPS(targetFPS);

    // main loop
    while (!rl.windowShouldClose()) {
        // Apply the filter to our existing array and colorize it into the color image array
        try derivative_filter.filterImage(imageArray[0..]);
        colorize.colorizeTexture(imageArray[0..], imageColorArray[0..]);

        // Now, simply updating the existing texture with the new data
        rl.updateTexture(tex, @ptrCast(&imageColorArray));

        rl.beginDrawing();

        rl.clearBackground(.white);
        // this draws the texture and scales it up to screen size
        rl.drawTexturePro(
            tex,
            .{
                .x = 0,
                .y = 0,
                .width = @floatFromInt(textureWidth),
                .height = @floatFromInt(textureHeight)
            },
            .{
                .x = 0,
                .y = 0,
                .width = @floatFromInt(screenWidth),
                .height = @floatFromInt(screenHeight)
            },
            .{ .x = 0, .y = 0},
            0,
            rl.Color.white
        );
        rl.drawFPS(10, 10);

        rl.endDrawing();
    }
}
