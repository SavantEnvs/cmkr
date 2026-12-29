// Fuzzes cmkr's public entry point: cmkr::gen::generate_cmake() over a directory holding the
// fuzz input as cmake.toml (toml11 parse -> parser::Project -> Generator).
#include "cmake_generator.hpp"
#include "fs.hpp"

#include <cstdint>
#include <cstdlib>
#include <exception>
#include <fstream>
#include <string>
#include <unistd.h>

static std::string g_dir;

// generate_cmake() also writes vcpkg.json relative to the cwd, so run inside a private dir.
extern "C" int LLVMFuzzerInitialize(int *, char ***) {
    const char *tmp = getenv("TMPDIR");
    std::string tmpl = std::string(tmp && *tmp ? tmp : "/tmp") + "/cmkr-fuzz-XXXXXX";
    if (!mkdtemp(&tmpl[0])) abort();
    g_dir = tmpl;
    if (chdir(g_dir.c_str()) != 0) abort();
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    // Each input starts from an empty directory: nothing is kept between inputs.
    std::error_code ec;
    for (const auto &entry : fs::directory_iterator(g_dir, ec)) {
        fs::remove_all(entry.path(), ec);
    }
    {
        std::ofstream ofs(g_dir + "/cmake.toml", std::ios::binary);
        ofs.write(reinterpret_cast<const char *>(data), size);
    }
    try {
        cmkr::gen::generate_cmake(g_dir.c_str());
    } catch (const std::exception &) {
        // cmkr reports invalid configs by throwing; that is its documented error path.
        return -1;
    }
    return 0;
}
