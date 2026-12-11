#include <jni.h>
#include <algorithm>
#include <array>
#include <cstdint>
#include <map>
#include <mutex>
#include <random>
#include <string>
#include <vector>
#include "CStockfish.h"

extern "C" {
using Classify = int32_t (*)(void*, const float*, int32_t, float*, int32_t);
char* cbm_recognize(const uint8_t*, int32_t, int32_t, Classify, void*);
char* cbm_position(const char*);
char* cbm_move(const char*, const char*);
void cbm_free(char*);
}

namespace {
struct Model {
    JNIEnv* env;
    jobject object;
    jmethodID method;
};

int32_t classify(void* context, const float* input, int32_t inputCount,
                 float* output, int32_t outputCount) {
    auto& model = *static_cast<Model*>(context);
    auto inputArray = model.env->NewFloatArray(inputCount);
    if (!inputArray) return 0;
    model.env->SetFloatArrayRegion(inputArray, 0, inputCount, input);
    auto result = static_cast<jfloatArray>(
        model.env->CallObjectMethod(model.object, model.method, inputArray));
    model.env->DeleteLocalRef(inputArray);
    if (model.env->ExceptionCheck()) return 0;
    if (!result) return 0;
    bool valid = model.env->GetArrayLength(result) == outputCount;
    if (valid) model.env->GetFloatArrayRegion(result, 0, outputCount, output);
    model.env->DeleteLocalRef(result);
    return valid && !model.env->ExceptionCheck();
}

jstring takeString(JNIEnv* env, char* value) {
    auto result = env->ExceptionCheck() ? nullptr :
        env->NewStringUTF(value ? value : R"({"error":"unexpected"})");
    cbm_free(value);
    return result;
}

std::string string(JNIEnv* env, jstring value) {
    if (!value) return {};
    const auto* bytes = env->GetStringUTFChars(value, nullptr);
    if (!bytes) return {};
    std::string result(bytes);
    env->ReleaseStringUTFChars(value, bytes);
    return result;
}

struct Search {
    std::string best;
    int score = 0;
    int depth = 0;
    bool mate = false;
    struct Line {
        std::string move;
        int score = 0;
        bool mate = false;
    };
    std::map<int, std::array<Line, 4>> iterations;
    int lineCount = 1;
};

void report(void* context, const sf_info* info) {
    auto& result = *static_cast<Search*>(context);
    if (info->multipv == 1) {
        result.score = info->score_value;
        result.mate = info->score_kind == SF_SCORE_MATE;
        result.depth = info->depth;
    }
    const int index = info->multipv - 1;
    if (index < 0 || index >= 4) return;
    result.lineCount = std::max(result.lineCount, info->multipv);
    auto& line = result.iterations[info->depth][index];
    line = {};
    if (info->bound == SF_BOUND_EXACT && info->pv && *info->pv) {
        const std::string pv(info->pv);
        line = {pv.substr(0, pv.find(' ')), info->score_value, info->score_kind == SF_SCORE_MATE};
    }
    while (result.iterations.size() > 3) result.iterations.erase(result.iterations.begin());
}

void finish(void* context, const char* best, const char*) {
    static_cast<Search*>(context)->best = best;
}

void chooseVariation(Search& result) {
    if (result.mate || result.lineCount < 2) return;
    for (auto iteration = result.iterations.rbegin(); iteration != result.iterations.rend(); ++iteration) {
        const auto& lines = iteration->second;
        const auto& principal = lines.front();
        if (principal.mate || std::any_of(lines.begin(), lines.begin() + result.lineCount,
                                         [](const auto& line) { return line.move.empty(); })) continue;
        std::vector<Search::Line> options;
        for (int index = 1; index < result.lineCount; ++index) {
            const auto& line = lines[index];
            if (!line.mate && line.move != principal.move && line.score <= principal.score &&
                principal.score - line.score <= 150 && !(principal.score >= 0 && line.score < 0)) {
                options.push_back(line);
            }
        }
        if (!options.empty()) {
            std::mt19937 random(std::random_device{}());
            const auto selected = std::uniform_int_distribution<size_t>(0, options.size() - 1)(random);
            result.best = options[selected].move;
            result.score = options[selected].score;
            result.depth = iteration->first;
        }
        return;
    }
}

std::mutex engineMutex;
sf_engine* engine = nullptr; // One immutable network for this Android process.
} // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_com_motomatic_chessbestmove_NativeBridge_recognize(
    JNIEnv* env, jclass, jbyteArray data, jint width, jint height, jobject classifier) {
    if (!data || !classifier || width < 1 || height < 1 || width > 4096 || height > 4096 ||
        env->GetArrayLength(data) != static_cast<int64_t>(width) * height * 4) {
        return env->NewStringUTF(R"({"error":"invalidImage"})");
    }
    const auto type = env->GetObjectClass(classifier);
    const auto method = env->GetMethodID(type, "classify", "([F)[F");
    env->DeleteLocalRef(type);
    if (!method) return nullptr;
    Model model{env, classifier, method};
    const auto size = env->GetArrayLength(data);
    std::vector<uint8_t> pixels(size);
    env->GetByteArrayRegion(data, 0, size, reinterpret_cast<jbyte*>(pixels.data()));
    if (env->ExceptionCheck()) return nullptr;
    return takeString(env, cbm_recognize(pixels.data(), width, height, classify, &model));
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_motomatic_chessbestmove_NativeBridge_position(JNIEnv* env, jclass, jstring fen) {
    return takeString(env, cbm_position(string(env, fen).c_str()));
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_motomatic_chessbestmove_NativeBridge_move(
    JNIEnv* env, jclass, jstring fen, jstring uci) {
    return takeString(env, cbm_move(string(env, fen).c_str(), string(env, uci).c_str()));
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_motomatic_chessbestmove_NativeBridge_search(
    JNIEnv* env, jclass, jstring networkDir, jstring fen, jint milliseconds, jboolean varied) {
    std::lock_guard<std::mutex> lock(engineMutex);
    if (!engine) {
        char error[256]{};
        engine = sf_engine_create(string(env, networkDir).c_str(), error, sizeof(error));
        if (!engine) return env->NewStringUTF(R"({"error":"engineUnavailable"})");
    }
    Search result;
    char error[256]{};
    if (!sf_engine_start_search(engine, string(env, fen).c_str(),
                                std::clamp(milliseconds, 500, 30000), 0, varied ? 4 : 1,
                                report, finish, &result, error, sizeof(error))) {
        return env->NewStringUTF(R"({"error":"invalidPosition"})");
    }
    sf_engine_wait(engine);
    if (varied) chooseVariation(result);
    // The bridge returns UCI notation. Refuse unexpected strings before composing JSON.
    if (result.best.size() < 4 || result.best.size() > 5 ||
        result.best.find_first_not_of("abcdefgh12345678qnr") != std::string::npos) {
        return env->NewStringUTF(R"({"error":"noMove"})");
    }
    const std::string response = "{\"uci\":\"" + result.best + "\",\"score\":" +
        std::to_string(result.score) + ",\"mate\":" + (result.mate ? "true" : "false") +
        ",\"depth\":" + std::to_string(result.depth) + "}";
    return env->NewStringUTF(response.c_str());
}
