## RandomGradientEffect

Small Zig + raylib demo that starts from a random grayscale image, 
repeatedly applies a recursive derivative filter, 
and colorizes the result with a sunset-style gradient.

This is a simple visual experiment and my first Zig project.

![ScreenShot](docs/screenshot.png)

### Run

```sh
zig build run
```

### Notes

- Requires Zig `0.16.0`
- Uses `raylib-zig`
- The filter mixes the original image with the filtered result to produce the evolving effect
