// A float matrix multiply over three std::vector buffers, with values that
// are not small integers, so the sums round: xcc calls its matrix kernel for
// the nest, which fuses each multiply-add as clang++ does, and prints the
// bits clang++'s build prints.
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <vector>

constexpr uint32_t M = 64;

int main(int argc, char**)
    {
    std::vector<float> a(M * M), b(M * M), c(M * M);
    for (uint32_t i = 0; i < M * M; i++)
        {
        a[i] = static_cast<float>((i * 7u + argc) % 101u) / 7.0f - 3.0f;
        b[i] = static_cast<float>((i * 13u + 5u) % 97u) / 11.0f - 2.5f;
        }
    // Twice, with one element of a changed before each product.
    for (uint32_t r = 0; r < 2; r++)
        {
        a[r * 3] = a[r * 3] + 0.5f;
        for (uint32_t i = 0; i < M; i++)
            for (uint32_t j = 0; j < M; j++)
                {
                float s = 0.0f;
                for (uint32_t k = 0; k < M; k++)
                    s = s + a[i * M + k] * b[k * M + j];
                c[i * M + j] = s;
                }
        }
    uint32_t h = 0;
    for (float v : c)
        {
        uint32_t u;
        std::memcpy(&u, &v, 4);
        h = h * 31u + u;
        }
    std::printf("%08x %.9g %.9g\n", h, c[0], c[M * M - 1]);
    return 0;
    }
