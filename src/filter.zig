const std = @import("std");
const math = std.math;
const Complex = std.math.Complex;
const C = Complex(f32);

/// Provides a recursive implementation of an derivative signal filter.
/// It's used in a column-by-column and row-by-row approach to filter an image.
/// Essentially, it computes the derivative in x-direction (dx) and y-direction dy
/// and returns sqrt(dx^2 + dy^2).
/// Since this is for demo purposes only, it will also mix the filtered image with the
/// original one. So if `mixFactor` is not 0, then the result is
/// mixFactor*orig_image + (1-mixFactor)*sqrt(dx^2 + dy^2)
pub fn DerivativeFilter(comptime T: type) type {

    const FilterCoefficients = struct {
        n0: T,
        n1: T,
        n2: T,
        n3: T,
        d1: T,
        d2: T,
        d3: T,
        d4: T,
    };

    return struct {
        const Self = @This();

        /// Width of the image
        width: usize,
        /// Height of the image
        height: usize,
        /// Standard deviation of the Gaussian
        sigma: T,
        /// Factor to determine how much of the original image should remain.
        /// Value of 0 indicates pure derivative filter
        mixFactor: T,
        /// A factor that caps high values in the result and allows for compressing the color range.
        /// Sensible values are 5.0-20.0 with 7.0 the default. Higher values will give a more wave-like feeling
        /// while values below 10.0 will create a more mesmerizing and chaotic feeling.
        capValue: T,
        /// Internal floating point copy of the original data
        orig_img: []T,
        /// Internal image for the dx direction
        dx_img: []T,
        /// Internal image for the dy direction
        dy_img: []T,
        /// Internal scaling factor
        scale_factor: ?T,
        /// Allocator for heap memory
        filter_coefficients: ?FilterCoefficients,
        allocator: std.mem.Allocator,

        /// Create a new filter from given parameters
        pub fn init(sigma: T, mixFactor: T, capValue: T, width: usize, height: usize, allocator: std.mem.Allocator) !Self {
            const orig_img= try allocator.alloc(T, width*height);
            errdefer allocator.free(orig_img);

            const dx_img= try allocator.alloc(T, width*height);
            errdefer allocator.free(dx_img);

            const dy_img = try allocator.alloc(T, width*height);
            errdefer allocator.free(dy_img);


            return Self {
                .scale_factor = null,
                .sigma = sigma,
                .mixFactor = mixFactor,
                .capValue = capValue,
                .width = width,
                .height = height,
                .orig_img = orig_img,
                .dx_img = dx_img,
                .dy_img = dy_img,
                .filter_coefficients = null,
                .allocator = allocator,
            };
        }

        /// Free up allocated memory
        pub fn deinit(self: *Self) void {
            self.allocator.free(self.orig_img);
            self.allocator.free(self.dx_img);
            self.allocator.free(self.dy_img);
            self.orig_img = &.{};
            self.dx_img = &.{};
            self.dy_img = &.{};
        }

        /// Copies image data into the filter's working arrays
        fn initializeData(image: []u8, width: usize, height: usize, orig_img: []T, dx_img: []T, dy_img: []T) void {
            for (0..height) |y| {
                for (0..width) |x| {
                    const src_index = y * width + x;
                    const value: T = @floatFromInt(image[src_index]);

                    orig_img[src_index] = value;
                    dx_img[src_index] = value;
                    dy_img[x * width + y] = value;
                }
            }
        }

        /// Main filter function to call if you want to filter an 8-bit, grayscale image
        pub  fn filterImage(self: *Self, data: []u8) !void {
            initializeData(
                data[0..],
                self.width,
                self.height,
                self.orig_img[0..],
                self.dx_img[0..],
                self.dy_img[0..]
            );

            // filter in x direction
            var yp = try self.allocator.alloc(T, self.width);
            defer self.allocator.free(yp);

            var ym= try self.allocator.alloc(T, self.width);
            defer self.allocator.free(ym);

            for (0..self.height) |y| {
                // y = 0 -> 0..511
                // y = 1 -> 512..1023
                const row = self.dx_img[y * self.width .. (y + 1) * self.width];
                try self.derivativeFilter1D(row, yp[0..], ym[0..]);
            }

            // reallocate the memory in case width and height are not equal
            yp = try self.allocator.realloc(yp, self.height);
            ym = try self.allocator.realloc(ym, self.width);

            for (0..self.width) |x| {
                const col = self.dy_img[x * self.height .. (x + 1) * self.height];
                try self.derivativeFilter1D(col, yp[0..], ym[0..]);
            }

            // calculate sqrt(dx^2 + dy^2)
            var max: T = 0.0;
            for (0..self.height) |y| {
                for (0..self.width) |x| {
                    const id = y * self.width + x;
                    const dx_value = self.dx_img[id];
                    const idT = x * self.height + y;
                    const dy_value = self.dy_img[idT];

                    self.dx_img[id] = @sqrt(dx_value * dx_value + dy_value * dy_value);
                    self.dy_img[idT] = self.dx_img[id];
                    self.dx_img[id] = @min(self.dx_img[id], self.capValue);
                    max = if (self.dx_img[id] > max) self.dx_img[id] else max;
                }
            }
            if (max < 0.001) max = 0.001;

            // scale, flatten and transform data into u8 "data" buffer
            for (0..self.width * self.height) |i| {
                data[i] = @intFromFloat(self.mixFactor * self.orig_img[i] + (1 - self.mixFactor) * self.dx_img[i] / max * 255.0);
            }
        }

        /// Just a complex exponential since there doesn't seem to be a build-in version
        fn cexp(z: C) C {
            const e = @exp(z.re);
            const ri = z.im;
            return C.init(e * @cos(ri), e * @sin(ri));
        }


        /// Calculates the normalization factor for the filter coefficients.
        fn getNormalizationFactor(self: *Self, sigma: T, n1: f32, n2: f32, n3: f32, d1: f32, d2: f32, d3: f32, d4: f32, signed: bool) f32 {
            if (self.scale_factor) |value| return value;
            const omega = C.init(1.0 / sigma, 0.0);
            const z = cexp(omega.mulbyi());
            const zp = z.reciprocal();

            // Forward causal part
            // Python: Dp = 1.0 + d1*zp + d2*zp**2 + d3*zp**3 + d4*zp**4
            const Dp = C.init(d4, 0.0)
                .mul(zp).add(C.init(d3, 0.0))
                .mul(zp).add(C.init(d2, 0.0))
                .mul(zp).add(C.init(d1, 0.0))
                .mul(zp).add(C.init(1.0, 0.0));

            // Python: Np = n1*zp + n2*zp**2 + n3*zp**3
            const Np = C.init(n3, 0.0)
                .mul(zp).add(C.init(n2, 0.0))
                .mul(zp).add(C.init(n1, 0.0))
                .mul(zp);

            // Backward anti-causal part
            // Python: Dm = 1.0 + d1*z + d2*z**2 + d3*z**3 + d4*z**4
            const Dm = C.init(d4, 0.0)
                .mul(z).add(C.init(d3, 0.0))
                .mul(z).add(C.init(d2, 0.0))
                .mul(z).add(C.init(d1, 0.0))
                .mul(z).add(C.init(1.0, 0.0));

            // Python: Nm = -n1*z - n2*z**2 - n3*z**3
            const Nm = C.init(-n3, 0.0)
                .mul(z).sub(C.init(n2, 0.0))
                .mul(z).sub(C.init(n1, 0.0))
                .mul(z);

            // Python: Hraw = Np / Dp + Nm / Dm
            const t1 = Np.div(Dp);
            const Hraw: C = Nm.div(Dm).add(t1);


            if (signed)
                {
                    // Python: sigma * math.exp(0.5) * (Hraw / 1j).real
                    const result = sigma * @exp(0.5) * (Hraw.div(C.init(0.0, 1.0)).re);
                    self.scale_factor = result;
                    return result;
                }
            else
                {
                    // Python: sigma * math.exp(0.5) * abs(Hraw)
                    const result = sigma * @exp(0.5) * Hraw.magnitude();
                    self.scale_factor = result;
                    return result;
                }
        }

        /// Calculates the necessary coefficients for the recursive filter formula
        fn calculateFilterCoefficients(self: *Self) FilterCoefficients {
            if (self.filter_coefficients) |coeffs| return coeffs;
            const A0 = 0.6494024008440620;
            const A1 = 0.9557370760729773;
            const B0 = 1.5159726670750566;
            const B1 = 1.5267608734791140;
            const C0 = -0.6472105276644291;
            const C1 = -4.5306923044570760;
            const W0 = 2.0718953658782650;
            const W1 = 0.6719055957689513;

            const s = self.sigma;

            var n1 = @exp(-B1 / s) * (C1 * @sin(W1 / s) - (C0 + 2.0 * A0) * @cos(W1 / s)) +
                @exp(-B0 / s) * (A1 * @sin(W0 / s) - (2.0 * C0 + A0) * @cos(W0 / s));
            var n2 = 2.0 * @exp(-(B0 + B1) / s) * ((A0 + C0) * @cos(W1 / s) * @cos(W0 / s) - A1 * @cos(W1 / s) * @sin(W0 / s) - C1 * @cos(W0 / s) * @sin(W1 / s)) + C0 * @exp(-2.0 * B0 / s) + A0 * @exp(-2.0 * B1 / s);
            var n3 = @exp(-(B1 + 2.0 * B0) / s) * (C1 * @sin(W1 / s) - C0 * @cos(W1 / s)) + @exp(-(B0 + 2.0 * B1) / s) * (A1 * @sin(W0 / s) - A0 * @cos(W0 / s));
            const d1 = -2.0 * @exp(-B0 / s) * @cos(W0 / s) -
                2.0 * @exp(-B1 / s) * @cos(W1 / s);
            const d2 = 4.0 * @exp(-(B0 + B1) / s) * @cos(W0 / s) * @cos(W1 / s) + @exp(-2.0 * B0 / s) + @exp(-2.0 * B1 / s);
            const d3 = -2.0 * @exp(-(B0 + 2.0 * B1) / s) * @cos(W0 / s) - 2.0 * @exp(-(B1 + 2.0 * B0) / s) * @cos(W1 / s);
            const d4 = @exp(-2.0 * (B0 + B1) / s);
            const scaling = self.getNormalizationFactor(s, n1, n2, n3, d1, d2, d3, d4, false);

            n1 /= scaling;
            n2 /= scaling;
            n3 /= scaling;

            const coeffs: FilterCoefficients = .{
                .n0 = 0.0,
                .n1 = n1,
                .n2 = n2,
                .n3 = n3,
                .d1 = d1,
                .d2 = d2,
                .d3 = d3,
                .d4 = d4
            };
            self.filter_coefficients = coeffs;
            return coeffs;
        }

        /// Filters exactly one row or column
        fn derivativeFilter1D(self: *Self, data: []T, yp: []T, ym: []T) !void {

            const c = self.calculateFilterCoefficients();
            const N = data.len;

            // Forward pass of the recursive filter
            for (0..N) |i| {
                const xi0 = data[i];
                const xi1 = if (i >= 1) data[i - 1] else 0.0;
                const xi2 = if (i >= 2) data[i - 2] else 0.0;
                const xi3 = if (i >= 3) data[i - 3] else 0.0;
                const yi1 = if (i >= 1) yp[i - 1] else 0.0;
                const yi2 = if (i >= 2) yp[i - 2] else 0.0;
                const yi3 = if (i >= 3) yp[i - 3] else 0.0;
                const yi4 = if (i >= 4) yp[i - 4] else 0.0;

                yp[i] = (c.n0 * xi0 + c.n1 * xi1 + c.n2 * xi2 + c.n3 * xi3 - c.d1 * yi1 - c.d2 * yi2 - c.d3 * yi3 - c.d4 * yi4);
            }

            // Backward path of the filter
            const m1 = -c.n1;
            const m2 = -c.n2;
            const m3 = -c.n3;
            const m4: f32 = 0.0;

            for (0..N) |index| {
                const i = N - 1 - index;
                const xi1 = if (i + 1 < N) data[i + 1] else 0.0;
                const xi2 = if (i + 2 < N) data[i + 2] else 0.0;
                const xi3 = if (i + 3 < N) data[i + 3] else 0.0;
                const xi4 = if (i + 4 < N) data[i + 4] else 0.0;
                const yi1 = if (i + 1 < N) ym[i + 1] else 0.0;
                const yi2 = if (i + 2 < N) ym[i + 2] else 0.0;
                const yi3 = if (i + 3 < N) ym[i + 3] else 0.0;
                const yi4 = if (i + 4 < N) ym[i + 4] else 0.0;

                ym[i] = (m1 * xi1 + m2 * xi2 + m3 * xi3 + m4 * xi4 - c.d1 * yi1 - c.d2 * yi2 - c.d3 * yi3 - c.d4 * yi4);
            }

            for (0..N) |i| {
                data[i] = ym[i] + yp[i];
            }
        }
    };
}
