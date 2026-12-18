// Match the offline draw_programs.py reference. Operate only on disassembly
// from the pinned DXC, and validate both the input and the final interface.
#include "Link.hpp"
#include <algorithm>
#include <charconv>
#include <cctype>
#include <cstring>
#include <format>
#include <span>

namespace draw_link {
namespace {
using std::string, std::string_view, std::to_string, std::format;
using Strings = std::vector<string>;
using Names = std::array<string_view, 3>;
constexpr Names attributes{"AVMPOS", "AVMLIMITS", "AVMSTYLE"};
constexpr Names varyings{"AVMLOCAL", "AVMBOX", "AVMEFFECT"};
struct Helper {
    string code;
    std::array<string, 4> values;
    Strings declarations;
};
#include "DrawHelpers.hpp"

struct Field {
    string name;
    unsigned index, system, type, reg, mask, precision;
    bool operator==(const Field &) const = default;
};
using Fields = std::vector<Field>;
using View = std::span<const uint8_t>;
unsigned word(View data, size_t offset) {
    require(offset <= data.size() && data.size() - offset >= 4, "truncated DXIL");
    unsigned n;
    memcpy(&n, data.data() + offset, 4);
    return n;
}
Fields signature(View blob, string_view tag = "OSG1") {
    require(blob.size() >= 32 && blob.size() <= 4u << 20 && !memcmp(blob.data(), "DXBC", 4) &&
                word(blob, 24) == blob.size(),
            "invalid shader container");
    auto n = word(blob, 28);
    require(n && n <= 128, "invalid chunk count");
    for (unsigned i = 0; i < n; ++i) {
        size_t base = word(blob, 32 + 4 * i);
        if (base + 4 > blob.size() || memcmp(blob.data() + base, tag.data(), 4))
            continue;
        size_t size = word(blob, base + 4);
        require(base + 8 + size <= blob.size(), "truncated signature");
        auto data = blob.subspan(base + 8, size);
        size_t count = word(data, 0), start = word(data, 4);
        require(count <= 128 && start >= 8 && start + 32 * count <= size, "invalid signature length");
        Fields fields;
        for (unsigned k = 0; k < count; ++k) {
            auto row = data.subspan(start + 32 * k, 32);
            size_t offset = word(row, 4);
            require(word(row, 0) == 0 && offset >= start + 32 * count && offset < size, "invalid semantic");
            string name;
            while (offset < size && data[offset]) {
                unsigned c = data[offset++];
                require(c < 128, "invalid semantic");
                name.push_back(char(c >= 'a' && c <= 'z' ? c - 32 : c));
            }
            require(!name.empty() && offset < size, "invalid semantic");
            fields.push_back(
                {name, word(row, 8), word(row, 12), word(row, 16), word(row, 20), row[24], word(row, 28)});
        }
        return fields;
    }
    throw std::runtime_error("missing signature");
}
void check_pair(const Fields &vs, const Fields &ps) {
    auto same = [](const Field &a, const Field &b) { return a.name == b.name && a.index == b.index; };
    for (auto &a : vs)
        for (auto &b : vs)
            require(&a == &b || !same(a, b), "ambiguous vertex outputs");
    for (auto &in : ps) {
        if (in.name == "SV_ISFRONTFACE" || in.name == "SV_PRIMITIVEID" || in.name == "SV_SAMPLEINDEX" ||
            in.name == "SV_COVERAGE")
            continue;
        if (!std::ranges::any_of(vs, [&](auto &out) {
                return same(in, out) && out.type == in.type && out.reg == in.reg &&
                       (in.mask & out.mask) == in.mask;
            }))
            throw std::runtime_error("unmatched pixel input " + in.name + to_string(in.index));
    }
}

unsigned number(string_view s) {
    unsigned n;
    auto r = std::from_chars(s.data(), s.data() + s.size(), n);
    require(r.ec == std::errc{} && r.ptr == s.data() + s.size() && n < 0x40000000, "invalid metadata number");
    return n;
}
Strings split(string_view row) {
    Strings fields;
    for (;;) {
        auto p = row.find(", ");
        fields.emplace_back(row.substr(0, p));
        if (p == row.npos)
            return fields;
        row.remove_prefix(p + 2);
    }
}
string join(const Strings &items) {
    string out;
    for (auto &item : items) {
        if (!out.empty())
            out += ", ";
        out += item;
    }
    return out;
}
void replace_all(string &s, const string &before, const string &after) {
    size_t p = 0;
    while ((p = s.find(before, p)) != s.npos) {
        s.replace(p, before.size(), after);
        p += after.size();
    }
}
string i32(unsigned n) { return "i32 " + to_string(n); }

struct Metadata {
    string &text;
    std::unordered_map<string, string> rows;
    string entry, inputs, outputs;
    unsigned next{};
    string ref(const string &key) const {
        string prefix = "\n!dx." + key + " = !{";
        auto start = text.find(prefix);
        require(start != text.npos, "missing DXIL metadata");
        start += prefix.size();
        return text.substr(start, text.find('}', start) - start);
    }
    explicit Metadata(string &s, const string &stage) : text(s) {
        for (size_t p = 0; (p = s.find("\n!", p)) != s.npos;) {
            ++p;
            auto line = string_view(s).substr(p, s.find('\n', p) - p);
            auto eq = line.find(" = ");
            if (line.size() < 2 || !isdigit((unsigned char)line[1]) || eq == line.npos)
                continue;
            next = std::max(next, number(line.substr(1, eq - 1)) + 1);
            auto rhs = line.substr(eq + 3);
            if (rhs.starts_with("!{") && rhs.ends_with("}"))
                rows.emplace(string(line.substr(0, eq)), string(rhs.substr(2, rhs.size() - 3)));
        }
        require(rows.at(ref("shaderModel")).starts_with("!\"" + stage + "\", i32 6,"), "wrong shader stage");
        entry = ref("entryPoints");
        require(text.find("  ret void") != text.npos && rows.contains(entry), "unsupported entry points");
        auto descriptor = split(rows.at(entry));
        require(descriptor.size() >= 5 && descriptor[1].starts_with("!\""), "missing stage signature");
        auto tables = split(rows.at(descriptor[2]));
        inputs = tables.at(0);
        outputs = tables.at(1);
    }
    void update(const string &key, const Strings &fields) {
        string line = "\n" + key + " = !{" + rows.at(key) + "}";
        auto p = text.find(line);
        require(p != text.npos, "missing metadata tuple");
        text.replace(p, line.size(), "\n" + key + " = !{" + join(fields) + "}");
    }
    // Append 3 rows without changing the author's signature. FrontFace
    // supplied by the rasterizer can occupy the first free VS register.
    unsigned extend(const string &table, const Names &names, unsigned reg = UINT32_MAX) {
        require(table.starts_with("!"), "absent signature table");
        auto items = split(rows.at(table));
        Strings face;
        unsigned end = 0;
        for (auto &item : items) {
            face = split(rows.at(item));
            end = std::max(end, number(face.at(8).substr(4)) + number(face.at(6).substr(4)));
        }
        string tail;
        if (reg == UINT32_MAX)
            reg = end;
        if (reg < end) {
            require(end == reg + 1 && face.at(1) == "!\"SV_IsFrontFace\"" && face.at(8) == i32(reg) &&
                        face.at(9) == "i8 0" && reg + 3 < 32,
                    "signature collision");
            tail = items.back();
            items.pop_back();
            unsigned id = unsigned(items.size());
            require(face[0] == i32(id), "unexpected FrontFace signature id");
            face[0] = i32(id + 3);
            face[8] = i32(reg + 3);
            update(tail, face);
            string op = "@dx.op.loadInput.i32(i32 4, ";
            replace_all(text, op + i32(id) + ",", op + i32(id + 3) + ",");
        }
        require(reg <= 29, "no room for draw parameters");
        unsigned first = unsigned(items.size());
        for (unsigned i = 0; i < 3; ++i) {
            int mode = names == attributes ? 0 : (i ? 1 : 2), width = names[i] == "AVMPOS" ? 3 : 4;
            items.push_back("!" + to_string(next));
            text += format(
                "\n!{} = !{{i32 {}, !\"{}\", i8 9, i8 0, !{}, i8 {}, i32 1, i8 {}, i32 {}, i8 0, !{}}}\n"
                "!{} = !{{i32 0}}\n!{} = !{{i32 3, i32 {}}}\n",
                next, first + i, names[i], next + 1, mode, width, reg + i, next + 2, next + 1, next + 2,
                (1 << width) - 1);
            next += 3;
        }
        if (!tail.empty())
            items.push_back(tail);
        update(table, items);
        return first;
    }
    // ForceEarlyDepthStencil otherwise writes depth for discarded pixels.
    void allow_discard() {
        auto props = split(rows.at(entry)).back();
        if (props == "null")
            return;
        auto items = split(rows.at(props));
        require(items.size() % 2 == 0, "invalid shader properties");
        for (size_t i = 0; i < items.size(); i += 2)
            if (items[i] == "i32 0") {
                auto &flags = items[i + 1];
                require(flags.starts_with("i64 "), "invalid shader flags");
                flags = "i64 " + to_string(std::stoll(flags.substr(4)) & ~8LL);
            }
        update(props, items);
    }
};

string store(unsigned id, unsigned channel) {
    return format("  call void @dx.op.storeOutput.f32(i32 5, i32 {}, i32 0, i8 {}, float ", id, channel);
}
void vertex(string &s, unsigned reg) {
    Metadata m(s, "vs");
    require(s.find("  ret void") == s.rfind("  ret void"), "ambiguous vertex return");
    auto src = m.extend(m.inputs, attributes), dst = m.extend(m.outputs, varyings, reg);
    string code;
    for (unsigned i = 0; i < 3; ++i)
        for (unsigned c = 0; c < 4; ++c) {
            auto value = format("%pass{}_{}", i, c);
            if (!i && c == 3)
                value = "1.000000e+00";
            else
                code +=
                    format("  {} = call float @dx.op.loadInput.f32(i32 4, i32 {}, i32 0, i8 {}, i32 undef)\n",
                           value, src + i, c);
            code += store(dst + i, c) + value + ")\n";
        }
    s.insert(s.find("  ret void"), code);
}
void depth_helper(string &s, unsigned reg) {
    Metadata m(s, "ps");
    auto inputs = split(m.rows.at(m.inputs));
    require(inputs.size() == 4, "invalid depth helper layout");
    for (unsigned i = 0; i < 3; ++i) {
        auto &key = inputs[i + 1];
        auto f = split(m.rows.at(key));
        require(f.at(1) == format("!\"{}\"", varyings[i]) && f.at(8) == i32(i + 1) && f.at(9) == "i8 0",
                "invalid depth helper input");
        f[8] = i32(reg + i);
        m.update(key, f);
    }
}
unsigned color_target(const Metadata &m, unsigned rt) {
    for (auto &id : split(m.rows.at(m.outputs))) {
        auto f = split(m.rows.at(id));
        if (f.size() >= 10 && f[1] == "!\"SV_Target\"" && f[2] == "i8 9" && f[3] == "i8 16" &&
            f[5] == "i8 0" && f[6] == "i32 1" && (f[7] == "i8 3" || f[7] == "i8 4") && f[8] == i32(rt) &&
            m.rows.at(f[4]) == i32(rt))
            return number(f[0].substr(4));
    }
    throw std::runtime_error("unexpected color output");
}
bool scalar(const string &v) {
    if (v.starts_with('%'))
        return v.size() > 1 && std::all_of(v.begin() + 1, v.end(), [](unsigned char c) {
                   return isalnum(c) || c == '.' || c == '_';
               });
    if (v.starts_with("0x"))
        return v.size() > 2 &&
               std::all_of(v.begin() + 2, v.end(), [](unsigned char c) { return isxdigit(c); });
    float f{};
    auto r = std::from_chars(v.data(), v.data() + v.size(), f, std::chars_format::scientific);
    return r.ec == std::errc{} && r.ptr == v.data() + v.size() && v.find('.') != v.npos;
}
// Only modify the last RGB stores. An optional earlier zero clear and all
// alpha, revealage and auxiliary outputs belong to the original material.
size_t colors(string &s, string &code, unsigned target, bool lit) {
    std::array<string, 3> marker, original;
    std::array<size_t, 3> at;
    for (unsigned i = 0; i < 3; ++i) {
        const auto &op = marker[i] = store(target, i);
        auto first = s.find(op), last = at[i] = s.rfind(op);
        if (first == s.npos ||
            (first != last && (s.find(op, first + 1) != last ||
                               !string_view(s).substr(first).starts_with(op + "0.000000e+00)"))))
            throw std::runtime_error("ambiguous color write " + to_string(i));
        size_t start = last + op.size();
        original[i] = s.substr(start, s.find(')', start) - start);
        require(scalar(original[i]), "unsupported color value");
    }
    auto [begin, end] = std::minmax_element(at.begin(), at.end());
#ifdef AVM_RISE_DRAW
    if (s.find("  br ", *begin) < *end) {
        // Some authored forward shaders compute R, G and B in separate
        // blocks. Move only the final stores, never their computations.
        // The DXIL validator checks dominance at the sole return.
        auto tail = s.find("  ret void");
        require(tail != s.npos && *end < tail, "unreachable color output");
        string rgb;
        for (unsigned i = 0; i < 3; ++i) {
            auto line = marker[i] + original[i] + ")";
            require(s.find(marker[i]) == at[i], "conditional RGB overwrite");
            rgb += line + "\n";
            s.replace(at[i], line.size(), line.size(), ' ');
        }
        s.insert(tail, rgb);
        *begin = tail;
    }
#else
    require(s.find("  br ", *begin) >= *end, "split RGB output blocks");
#endif
    auto values = EDGE.values;
    if (lit) {
        require(target == 0, "unexpected forward color target");
        code += format("\n  %avrg = call float @dx.op.binary.f32(i32 35, float {}, float {})"
                       "\n  %avpeak = call float @dx.op.binary.f32(i32 35, float %avrg, float {})"
                       "\n  %avlit = fmul fast float %avpeak, 1.500000e+00"
                       "\n  %avgain = call float @dx.op.binary.f32(i32 36, float %avlit, float 6.451200e+04)",
                       original[0], original[1], original[2]);
        for (unsigned i = 0; i < 3; ++i) {
            code += format("\n  %avtint{} = fmul fast float {}, %avgain", i, values[i]);
            values[i] = "%avtint" + to_string(i);
        }
    }
    for (unsigned i = 0; i < 3; ++i) {
        string blend = format("  %avd{0} = fsub fast float {1}, {2}\n"
                              "  %avm{0} = fmul fast float %avd{0}, {3}\n"
                              "  %avf{0} = fadd fast float %avm{0}, {2}\n{4}%avf{0})",
                              i, values[i], original[i], values[3], marker[i]);
        s.replace(s.rfind(marker[i]), marker[i].size() + original[i].size() + 1, blend);
    }
    return *begin;
}
void pixel(string &s, string_view kind, unsigned reg) {
    Metadata m(s, "ps");
    m.allow_discard();
    unsigned coords = m.extend(m.inputs, varyings, reg);
    bool cut = kind == "cut" || kind == "prepass";
    const auto &helper = cut ? CUT : EDGE;
    string code = helper.code;
    for (unsigned i = 0; i < 3; ++i)
        replace_all(code, "$slot" + to_string(i), to_string(coords + i));
    size_t at;
    if (cut) {
        size_t name = s.find("define void @");
        require(name != s.npos, "unsupported depth function");
        name += 13;
        at = s.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_", name);
        require(at != s.npos && at > name && s.compare(at, 5, "() {\n") == 0, "unsupported depth function");
        at += 5;
        code += "\n  %avk = fcmp ogt float " + helper.values[0] +
                ", 0.000000e+00"
                "\n  call void @dx.op.discard(i32 82, i1 %avk)";
    } else {
        require(s.find("  ret void") == s.rfind("  ret void"), "ambiguous pixel return");
        at = colors(s, code, color_target(m, kind == "deferred"), kind == "forward");
    }
    // When splitting a block, its outgoing phi edges now start at avend.
    string label = "0";
    size_t p = s.rfind("\n; <label>:", at);
    if (p != s.npos) {
        p += 11;
        label = s.substr(p, s.find_first_not_of("0123456789", p) - p);
        require(!label.empty(), "missing block number");
    }
    string edge = ", %" + label + " ]";
    for (p = at; (p = s.find(" = phi ", p)) != s.npos;) {
        auto end = s.find('\n', p);
        string line = s.substr(p, end - p);
        replace_all(line, edge, ", %avend ]");
        s.replace(p, end - p, line);
        p += line.size();
    }
    s.insert(at, "\n" + code + "\n  br label %avend\navend:\n");
    auto end = s.find("\n}\n");
    require(end != s.npos, "missing function end");
    if (cut && s.find("declare void @dx.op.discard(") == s.npos)
        s.insert(end + 3, "declare void @dx.op.discard(i32, i1)\n");
    for (auto &d : helper.declarations) {
        auto pos = d.find('@');
        string name = d.substr(pos, d.find('(', pos) - pos + 1);
        if (code.find(name) != code.npos && s.find(d.substr(0, d.find('(') + 1)) == s.npos)
            s.insert(end + 3, d + "\n");
    }
}
} // namespace

Bytes Linker::stage(const Bytes &source, string_view kind, unsigned reg) {
    // Draw/Compiler.cpp namespaces this directory by worker executable hash.
    auto id = format("{}/{}/{}/{}", abi, kind, reg, sha(source));
    auto key = sha(Bytes(id.begin(), id.end()));
#ifdef AVM_RISE_DRAW
    auto &entry = batch.get(key);
    std::call_once(entry.once, [&] { entry.bytes = resolve(source, kind, reg, key); });
    return entry.bytes;
#else
    if (auto it = stages.find(key); it != stages.end())
        return it->second;
    return stages[key] = resolve(source, kind, reg, key);
#endif
}

Bytes Linker::resolve(const Bytes &source, string_view kind, unsigned reg, const string &key) {
    Path path = cache / key;
    auto checksum = [&](const Bytes &program) {
        Bytes data(key.begin(), key.end());
        data.insert(data.end(), program.begin(), program.end());
        return sha(data);
    };
    try {
        auto data = read(path, (4u << 20) + 64);
        if (data.size() > 64) {
            Bytes payload(data.begin() + 64, data.end());
            if (string(data.begin(), data.begin() + 64) == checksum(payload) &&
                dx.validate(payload) == payload) {
                ++reused;
                return payload;
            }
        }
    } catch (const std::exception &) {
    } // Absent or corrupt cache. Regenerate below.
    require(dx.validate(source) == source, "unsigned or invalid stage");
    string text = dx.disassemble(source);
    if (kind == "vs")
        vertex(text, reg);
    else if (kind == "depth_helper")
        depth_helper(text, reg);
    else
        pixel(text, kind, reg);
    auto result = dx.assemble(text);
    try {
        auto hash = checksum(result);
        Bytes data(hash.begin(), hash.end());
        data.insert(data.end(), result.begin(), result.end());
        publish(path, data);
    } catch (const std::exception &) {
    } // A non-writable cache must not invalidate the result.
    return result;
}

Result Linker::link(const Bytes &vs, const Bytes &ps, unsigned role) {
    constexpr string_view names[]{"cut", "deferred", "forward", "prepass"};
    require(role < std::size(names), "unknown draw role");
    auto vin = signature(vs, "ISG1"), vout = signature(vs);
    require(!vin.empty() && std::ranges::any_of(vout, [](auto &f) { return f.name == "SV_POSITION"; }),
            "missing vertex position");
    Fields pin, pout;
    if (!ps.empty()) {
        pin = signature(ps, "ISG1");
        pout = signature(ps);
        if (pout.empty())
            role = 0;
    }
    auto has = [](const Names &list, const string &name) {
        return std::ranges::find(list, name) != list.end();
    };
    for (auto fields : {&vin, &vout, &pin})
        for (auto &f : *fields)
            require(!has(attributes, f.name) && !has(varyings, f.name), "already adapted");
    check_pair(vout, pin);
    unsigned last = std::ranges::max_element(vout, {}, &Field::reg)->reg;
    require(last < 29, "vertex output exhausted");
    unsigned reg = last + 1;
    if (role == 0)
        require(pout.empty(), "color or custom depth writes in a depth pass");
    else if (role == 3) {
        Fields expected;
        for (unsigned i = 0; i < 3; ++i)
            expected.push_back({"SV_TARGET", i, 64, 3, i, 15, 0});
        require(pout == expected, "unexpected prepass targets");
    } else
        require(std::ranges::any_of(pout,
                                    [&](auto &f) {
                                        return f.name == "SV_TARGET" && f.index == unsigned(role == 1) &&
                                               (f.mask & 7) == 7;
                                    }),
                "missing color target");
    if (ps.empty())
        require(role == 0 && std::ranges::find(vout, Field{"SV_POSITION", 0, 1, 3, 0, 15, 0}) != vout.end(),
                "unsupported depth position");
    auto v = stage(vs, "vs", reg);
    auto p =
        !ps.empty() ? stage(ps, names[role], reg) : (reg == 1 ? SHADOW : stage(SHADOW, "depth_helper", reg));
    auto vi = signature(v, "ISG1"), vo = signature(v), pi = signature(p, "ISG1");
    require(vi.size() == vin.size() + 3 && vo.size() == vout.size() + 3 &&
                std::equal(vin.begin(), vin.end(), vi.begin()) &&
                std::equal(vout.begin(), vout.end(), vo.begin()) && signature(p) == pout,
            "original interface changed");
    Fields linked;
    for (auto &f : pi)
        if (has(varyings, f.name))
            linked.push_back(f);
    require(linked.size() == 3, "missing draw inputs");
    for (unsigned i = 0; i < 3; ++i)
        require(vi[vin.size() + i].name == attributes[i] && vo[vout.size() + i].name == varyings[i] &&
                    vo[vout.size() + i] == linked[i],
                "draw interface mismatch");
    check_pair(vo, pi);
    return {std::move(v), std::move(p), role};
}
} // namespace draw_link
