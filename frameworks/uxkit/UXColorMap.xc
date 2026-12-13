// UXColorMap.xc — values to colours: a scale from 0 to 1 through a run of colour stops, for a heat
// map, a surface coloured by height, a legend.
//
//     UXColorMap* cm = UXColorMap.viridis();
//     u32 c = cm.colorFor(z, zMin, zMax);      // 0xAARRGGBB
//     u32 d = cm.colorAt(0.25);
//
// THE MAPS.  viridis, magma, inferno and plasma are the perceptually uniform scales (lightness rises
// steadily, and they read in grey and to most colour-blind eyes); cividis is tuned for red-green
// colour blindness; grey runs black to white.  Each is ten evenly spaced stops, joined linearly in
// RGB, which is how the published tables are usually sampled.  fromStops makes a map of an app's
// own.
//
// OUT OF RANGE.  A value below the range gets the first stop and one above it the last; NaN gets
// `nanColor` (a mid grey unless set).  colorAt clamps t the same way.
//
// The arithmetic is IEEE double with no library calls, so a map gives the same bytes on every target.
#import "Foundation.xc"

class UXColorMap : Object
    {
    u32* stops;   // 0xAARRGGBB, evenly spaced from t = 0 to t = 1
    i32 n;
    u32 nanColor;
    u8* name;

    void init(void)
        {
        nanColor = (u32)$FF808080;
        name = (u8*)"";
        }

    // ---- the maps ---------------------------------------------------------------------------------
    static UXColorMap* viridis(void)
        {
        return UXColorMap.ten((u8*)"viridis", (u32)$FF440154, (u32)$FF482878, (u32)$FF3E4989, (u32)$FF31688E, (u32)$FF26828E,
                              (u32)$FF1F9E89, (u32)$FF35B779, (u32)$FF6ECE58, (u32)$FFB5DE2B, (u32)$FFFDE725);
        }
    static UXColorMap* magma(void)
        {
        return UXColorMap.ten((u8*)"magma", (u32)$FF000004, (u32)$FF180F3D, (u32)$FF440F76, (u32)$FF721F81, (u32)$FF9E2F7F,
                              (u32)$FFCD4071, (u32)$FFF1605D, (u32)$FFFD9668, (u32)$FFFECA8D, (u32)$FFFCFDBF);
        }
    static UXColorMap* inferno(void)
        {
        return UXColorMap.ten((u8*)"inferno", (u32)$FF000004, (u32)$FF1B0C41, (u32)$FF4A0C6B, (u32)$FF781C6D, (u32)$FFA52C60,
                              (u32)$FFCF4446, (u32)$FFED6925, (u32)$FFFB9B06, (u32)$FFF7D13D, (u32)$FFFCFFA4);
        }
    static UXColorMap* plasma(void)
        {
        return UXColorMap.ten((u8*)"plasma", (u32)$FF0D0887, (u32)$FF46039F, (u32)$FF7201A8, (u32)$FF9C179E, (u32)$FFBD3786,
                              (u32)$FFD8576B, (u32)$FFED7953, (u32)$FFFB9F3A, (u32)$FFFDCA26, (u32)$FFF0F921);
        }
    static UXColorMap* cividis(void)
        {
        return UXColorMap.ten((u8*)"cividis", (u32)$FF00224E, (u32)$FF123570, (u32)$FF3B496C, (u32)$FF575D6D, (u32)$FF707173,
                              (u32)$FF8A8678, (u32)$FFA59C74, (u32)$FFC3B369, (u32)$FFE1CC55, (u32)$FFFEE838);
        }
    static UXColorMap* grey(void)
        {
        u32 s[2];
        s[0] = (u32)$FF000000;
        s[1] = (u32)$FFFFFFFF;
        UXColorMap* m = UXColorMap.fromStops(&s[0], (i32)2);
        m.name = (u8*)"grey";
        return m;
        }
    // A map by name ("viridis", "magma", "inferno", "plasma", "cividis", "grey"); nil for another.
    static UXColorMap* named(u8* nm)
        {
        if (nm == (u8*)0)
            {
            return (UXColorMap*)0;
            }
        String* s = String.withCString(nm);
        if (s.equals(String.withCString((u8*)"viridis")))
            {
            return UXColorMap.viridis();
            }
        if (s.equals(String.withCString((u8*)"magma")))
            {
            return UXColorMap.magma();
            }
        if (s.equals(String.withCString((u8*)"inferno")))
            {
            return UXColorMap.inferno();
            }
        if (s.equals(String.withCString((u8*)"plasma")))
            {
            return UXColorMap.plasma();
            }
        if (s.equals(String.withCString((u8*)"cividis")))
            {
            return UXColorMap.cividis();
            }
        if (s.equals(String.withCString((u8*)"grey")) || s.equals(String.withCString((u8*)"gray")))
            {
            return UXColorMap.grey();
            }
        return (UXColorMap*)0;
        }
    // An app's own: `count` stops (at least one), evenly spaced, copied.
    static UXColorMap* fromStops(u32* argb, i32 count)
        {
        UXColorMap* m = new UXColorMap();
        i32 k = count > (i32)0 && argb != (u32*)0 ? count : (i32)1;
        m.stops = new u32[(u32)k];
        for (i32 i = (i32)0; i < k; i = i + (i32)1)
            {
            m.stops[i] = count > (i32)0 && argb != (u32*)0 ? argb[i] : (u32)$FF808080;
            }
        m.n = k;
        return m;
        }
    static UXColorMap* ten(u8* nm, u32 a, u32 b, u32 c, u32 d, u32 e, u32 f, u32 g, u32 h, u32 i, u32 j)
        {
        u32 s[10];
        s[0] = a;
        s[1] = b;
        s[2] = c;
        s[3] = d;
        s[4] = e;
        s[5] = f;
        s[6] = g;
        s[7] = h;
        s[8] = i;
        s[9] = j;
        UXColorMap* m = UXColorMap.fromStops(&s[0], (i32)10);
        m.name = nm;
        return m;
        }

    // ---- using one --------------------------------------------------------------------------------
    i32 stopCount(void)
        {
        return n;
        }
    u32 stop(i32 i)
        {
        return i >= (i32)0 && i < n ? stops[i] : nanColor;
        }
    void setNanColor(u32 argb)
        {
        nanColor = argb;
        }
    // The colour at t in [0, 1] (clamped); NaN gives nanColor.
    u32 colorAt(double t)
        {
        if (t != t)
            {
            return nanColor;
            }
        if (n <= (i32)1)
            {
            return stops[0];
            }
        double c = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
        double x = c * (double)(n - (i32)1);
        i32 i = (i32)x;
        if (i >= n - (i32)1)
            {
            return stops[n - (i32)1];
            }
        double f = x - (double)i;
        return UXColorMap.mix(stops[i], stops[i + (i32)1], f);
        }
    // The colour for v on the range lo..hi (lo at the first stop); a range of no width gives the middle.
    u32 colorFor(double v, double lo, double hi)
        {
        if (v != v)
            {
            return nanColor;
            }
        double span = hi - lo;
        if (!(span > 0.0) && !(span < 0.0))
            {
            return self.colorAt(0.5);
            }
        return self.colorAt((v - lo) / span);
        }
    // Linear in each channel, alpha too, rounded to nearest.
    static u32 mix(u32 a, u32 b, double f)
        {
        u32 out = (u32)0;
        for (i32 k = (i32)0; k < (i32)4; k = k + (i32)1)
            {
            u32 sh = (u32)(k * (i32)8);
            double ca = (double)((a >> sh) & (u32)255);
            double cb = (double)((b >> sh) & (u32)255);
            double v = ca + (cb - ca) * f + 0.5;
            u32 iv = (u32)v;
            out = out | ((iv > (u32)255 ? (u32)255 : iv) << sh);
            }
        return out;
        }
    }
