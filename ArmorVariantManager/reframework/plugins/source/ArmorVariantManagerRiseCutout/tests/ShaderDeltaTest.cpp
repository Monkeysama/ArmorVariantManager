#include "../ShaderDelta.hpp"
#include <fstream>
#include <iostream>
#include <iterator>
#include <stdexcept>

int wmain(int argc, wchar_t** argv) {
    try {
        if (argc < 2 || argc > 3)
            throw std::runtime_error("usage: shader_delta_test bundle [output-prefix]");
        std::ifstream input(std::filesystem::path(argv[1]), std::ios::binary);
        if (!input)
            throw std::runtime_error("cannot read test bundle");
        const Bytes bytes{std::istreambuf_iterator<char>(input), std::istreambuf_iterator<char>()};
        const auto bundle = decode_shader_bundle(bytes);
        for (unsigned i = 0; i < bundle.entries.size(); ++i) {
            const auto& entry = bundle.entries[i];
            const auto operations = bundle.operations(i);
            if (operations.empty() || !entry.sourceSize || !entry.targetSize)
                throw std::runtime_error("empty material entry");
            if (argc == 3) {
                const auto output = std::filesystem::path(std::wstring(argv[2]) + std::to_wstring(i));
                std::ofstream file(output, std::ios::binary);
                file.write(reinterpret_cast<const char*>(entry.header.data()), entry.header.size());
                file.write(reinterpret_cast<const char*>(operations.data()), operations.size());
                if (!file)
                    throw std::runtime_error("cannot write decoded test entry");
            }
        }
        std::cout << "PASS: both material entries decoded\n";
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
