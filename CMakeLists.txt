cmake_minimum_required(VERSION 3.24)
set(CMAKE_OSX_DEPLOYMENT_TARGET 15.0 CACHE STRING "Minimum macOS version")
project(CallRec VERSION 0.1.0 LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(CTest)
if(BUILD_TESTING)
    add_executable(core-tests tests/core.cpp)
    target_include_directories(core-tests PRIVATE src)
    add_test(NAME core COMMAND core-tests)
endif()
if(NOT APPLE)
    message(STATUS "Only the portable tests can be built on this host")
    return()
endif()

enable_language(C OBJCXX OBJC)
set(CMAKE_OBJCXX_STANDARD 17)
include(FetchContent)
# whisper.cpp sets an older CMake policy baseline and defaults to dylibs on Mac.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "Link Whisper into the app" FORCE)
set(CMAKE_POLICY_DEFAULT_CMP0077 NEW)
set(WHISPER_BUILD_EXAMPLES OFF)
set(WHISPER_BUILD_TESTS OFF)
set(WHISPER_BUILD_SERVER OFF)
set(GGML_NATIVE OFF)
set(GGML_OPENMP OFF)
set(GGML_METAL_EMBED_LIBRARY ON)
FetchContent_Declare(whisper_src
    URL https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/4979e04f5dcaccb36057e059bbaed8a2f5288315
    URL_HASH SHA256=ec8e33f4c838ed459ad0a23da255c0262f150a6f54839a17e504ddf1495305d5)
FetchContent_MakeAvailable(whisper_src)
include(cmake/SpeexEcho.cmake)

set(model "${CMAKE_CURRENT_BINARY_DIR}/ggml-large-v3-turbo-q8_0.bin")
file(DOWNLOAD https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q8_0.bin?download=true
    "${model}" EXPECTED_HASH SHA256=317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1 TLS_VERIFY ON)
set(vad "${CMAKE_CURRENT_BINARY_DIR}/ggml-silero-v5.1.2.bin")
file(DOWNLOAD https://huggingface.co/ggml-org/whisper-vad/resolve/9ffd54a1e1ee413ddf265af9913beaf518d1639b/ggml-silero-v5.1.2.bin?download=true
    "${vad}" EXPECTED_HASH SHA256=29940d98d42b91fbd05ce489f3ecf7c72f0a42f027e4875919a28fb4c04ea2cf TLS_VERIFY ON)
# Incremental builds can retain resources removed from the target.
file(REMOVE "${CMAKE_CURRENT_BINARY_DIR}/CallRec.app/Contents/Resources/ggml-base.bin")
set(resources "${model}" "${vad}" "${whisper_src_SOURCE_DIR}/LICENSE" "${speexdsp_SOURCE_DIR}/COPYING" resources/Whisper-LICENSE.txt resources/Silero-LICENSE.txt resources/AppIcon.icns)
set_source_files_properties(${resources} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(CallRec MACOSX_BUNDLE src/App.mm src/Activity.mm src/Capture.mm src/Speech.cpp ${resources})
set_target_properties(CallRec PROPERTIES MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/resources/Info.plist")
target_compile_options(CallRec PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
target_link_libraries(CallRec PRIVATE callrec-echo whisper "-framework AppKit" "-framework AVFoundation" "-framework AVFAudio"
    "-framework CoreAudio" "-framework CoreMedia" "-framework CoreGraphics" "-framework ScreenCaptureKit" "-framework Foundation")
if(BUILD_TESTING)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME bundled-whisper COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/speech.py"
        "$<TARGET_FILE:CallRec>" "${whisper_src_SOURCE_DIR}/samples/jfk.wav")
endif()
