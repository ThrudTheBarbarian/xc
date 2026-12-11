// fmt.cpp — std::format with width, precision and base specifiers.
#include <cstdio>
#include <format>
#include <string>
int main() { std::string s = std::format("{} {:>5} {:.2f} {:x}", "hi", 42, 3.14159, 255); printf("%s\n", s.c_str()); }
