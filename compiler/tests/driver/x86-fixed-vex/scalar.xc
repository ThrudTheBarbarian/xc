// Scalar float code in a function with no wide register: built for one AVX
// level (-mavx2, -msimd=avx512) it takes the VEX forms throughout (#986).
#import "Stdio.xc"

float blend(float a, float b, float t)
	{
	float u = 1.0 - t;
	return a * u + b * t / (a + 2.0);
	}

void main(void)
	{
	float s = 0;
	for (u32 i = 1; i < 100; i++)
		s = blend(s, (float)i, 0.25);
	Stdio.printf("%f\n", (double)s);
	}
