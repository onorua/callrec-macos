# SpeexDSP ships an autotools build. Compile only the floating-point echo
# canceller and residual-echo postfilter into the offline app.
FetchContent_Declare(speexdsp
    URL https://downloads.xiph.org/releases/speex/speexdsp-1.2.1.tar.gz
    URL_HASH SHA256=8c777343e4a6399569c72abc38a95b24db56882c83dbdb6c6424a5f4aeb54d3d)
FetchContent_MakeAvailable(speexdsp)
set(dsp "${speexdsp_SOURCE_DIR}/libspeexdsp")
add_library(callrec-echo STATIC "${dsp}/mdf.c" "${dsp}/fftwrap.c" "${dsp}/smallft.c"
    "${dsp}/preprocess.c" "${dsp}/filterbank.c")
target_compile_definitions(callrec-echo PRIVATE FLOATING_POINT USE_SMALLFT EXPORT=)
target_include_directories(callrec-echo PUBLIC "${speexdsp_SOURCE_DIR}/include")
