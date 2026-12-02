// An unsigned matrix multiply over std::array locals: xcc calls its integer
// matrix kernel for the nest and prints what clang++'s build does.
#include <array>
#include <cstdio>
#include <cstdint>

constexpr uint32_t M = 32;

int main(int argc, char**)
    {
    std::array<uint32_t, M * M> a, b, c;
    for (uint32_t i = 0; i < M * M; i++)
        {
        a[i] = (i * 2654435761u + static_cast<uint32_t>(argc)) >> 5;
        b[i] = (i * 40503u) ^ 0x9e3779b9u;
        }
    // Twice, with one element of a changed before each product.
    for (uint32_t r = 0; r < 2; r++)
        {
        a[r * 3] = a[r * 3] + 1u;
        for (uint32_t i = 0; i < M; i++)
            for (uint32_t j = 0; j < M; j++)
                {
                uint32_t s = 0;
                for (uint32_t k = 0; k < M; k++)
                    s = s + a[i * M + k] * b[k * M + j];
                c[i * M + j] = s;
                }
        }
    uint32_t h = 0;
    for (uint32_t v : c)
        h = h * 31u + v;
    std::printf("%u %u %u\n", h, c[0], c[M * M - 1]);
    return 0;
    }
