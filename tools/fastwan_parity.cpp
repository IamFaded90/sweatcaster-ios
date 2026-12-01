#include "fastwan.h"
#include <algorithm>
#include <cmath>
#include <fstream>
#include <iostream>
#include <vector>

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    for (int file = 1; file < argc; ++file) {
        std::ifstream input(argv[file], std::ios::binary);
        int32_t shape[5]; double sparsity;
        input.read(reinterpret_cast<char *>(shape), sizeof(shape));
        input.read(reinterpret_cast<char *>(&sparsity), sizeof(sparsity));
        size_t count = 1;
        for (auto dim : shape) { if (dim < 1 || dim > 256) return 3; count *= size_t(dim); }
        if (count > 10'000'000) return 3;
        std::vector<std::vector<float>> values(6, std::vector<float>(count));
        for (int i = 0; i < 5; ++i) input.read(reinterpret_cast<char *>(values[i].data()), count * sizeof(float));
        if (!input) return 4;
        auto code = fw_vsa(values[0].data(), values[1].data(), values[2].data(), values[3].data(), values[5].data(),
            shape[0], shape[1], shape[2], shape[3], shape[4], sparsity, nullptr, nullptr);
        double maximum = 0, total = 0;
        for (size_t i = 0; i < count; ++i) {
            if (!std::isfinite(values[5][i]) || !std::isfinite(values[4][i])) return 5;
            const double error = std::abs(double(values[5][i]) - values[4][i]);
            maximum = std::max(maximum, error); total += error;
        }
        std::cout << argv[file] << " status=" << code << " max_abs=" << maximum << " mean_abs=" << total / count << '\n';
        if (code || maximum > 3e-5) return 1;
    }
    return 0;
}
