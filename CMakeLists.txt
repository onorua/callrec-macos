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

# Keep the helper native to the same architecture(s) as the recorder.
set(helper "${CMAKE_CURRENT_BINARY_DIR}/CallRecModels")
foreach(arch IN LISTS CMAKE_OSX_ARCHITECTURES)
    list(APPEND swift_archs --arch "${arch}")
endforeach()
add_custom_command(OUTPUT "${helper}"
    COMMAND /bin/sh "${CMAKE_CURRENT_SOURCE_DIR}/cmake/build-helper.sh" "${CMAKE_CURRENT_SOURCE_DIR}/speaker"
        "${CMAKE_CURRENT_BINARY_DIR}/swift" "${helper}" ${swift_archs}
    DEPENDS cmake/build-helper.sh speaker/Package.swift speaker/Package.resolved speaker/Sources/CallRecModels/Tool.swift VERBATIM)
set_source_files_properties("${helper}" PROPERTIES MACOSX_PACKAGE_LOCATION Helpers)
# Clean resources retained by incremental builds of the old bundle.
foreach(old ggml-base.bin ggml-large-v3-turbo-q8_0.bin ggml-silero-v5.1.2.bin)
    file(REMOVE "${CMAKE_CURRENT_BINARY_DIR}/CallRec.app/Contents/Resources/${old}")
endforeach()
set(resources "${whisper_src_SOURCE_DIR}/LICENSE" "${speexdsp_SOURCE_DIR}/COPYING" resources/Whisper-LICENSE.txt resources/Silero-LICENSE.txt resources/AppIcon.icns
    resources/whisper-v1.txt resources/community-1-v1.txt resources/SpeakerKit-LICENSE.txt resources/SpeakerKit-NOTICES.txt resources/Community-1-NOTICE.txt)
set_source_files_properties(${resources} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(CallRec MACOSX_BUNDLE src/App.mm src/Activity.mm src/Capture.mm src/Speech.cpp src/Models.mm "${helper}" ${resources})
set_target_properties(CallRec PROPERTIES MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/resources/Info.plist")
target_compile_options(CallRec PRIVATE $<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>)
target_link_libraries(CallRec PRIVATE callrec-echo whisper "-framework AppKit" "-framework AVFoundation" "-framework AVFAudio"
    "-framework CoreAudio" "-framework CoreMedia" "-framework CoreGraphics" "-framework ScreenCaptureKit" "-framework Foundation" "-framework UniformTypeIdentifiers")
if(BUILD_TESTING)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    add_test(NAME model-setup COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/models.py" "$<TARGET_FILE:CallRec>")
    option(CALLREC_TEST_INFERENCE "Test inference using explicitly installed models" OFF)
    if(CALLREC_TEST_INFERENCE)
        add_test(NAME local-whisper COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/tests/speech.py"
            "$<TARGET_FILE:CallRec>" "${whisper_src_SOURCE_DIR}/samples/jfk.wav")
    endif()
endif()
