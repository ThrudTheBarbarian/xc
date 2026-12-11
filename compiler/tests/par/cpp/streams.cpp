// streams.cpp — iostreams: ostringstream with manipulators (fixed,
// setprecision, hex) and istringstream extraction of ints and a word.
#include <cstdio>
#include <sstream>
#include <string>
#include <iomanip>
int main() {
    std::ostringstream o; o << "x=" << 42 << " y=" << std::fixed << std::setprecision(3) << 3.14159 << " " << std::hex << 255;
    std::istringstream in("10 20 30 abc"); int a, b, c; std::string w; in >> a >> b >> c >> w;
    printf("%s|%d|%s\n", o.str().c_str(), a + b + c, w.c_str());
}
