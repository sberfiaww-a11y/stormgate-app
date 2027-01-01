# Помощник, который держит ядро и системный прокси. Отдельная программа: права администратора нужны только ей.
# Среда выполнения C++ встроена: программе с правами администратора не нужны чужие библиотеки рядом с ней.
foreach(FLAGS CMAKE_CXX_FLAGS_DEBUG CMAKE_CXX_FLAGS_PROFILE CMAKE_CXX_FLAGS_RELEASE)
  string(REPLACE "/MD" "/MT" ${FLAGS} "${${FLAGS}}")
endforeach()

add_executable(StormGateCore WIN32 "main.cpp" "config_check.cpp" "proxy.cpp" "CoreHost.rc" "core_host.manifest")
target_compile_features(StormGateCore PUBLIC cxx_std_17)
target_compile_options(StormGateCore PRIVATE /W4 /WX /EHsc /utf-8)
target_compile_definitions(StormGateCore PRIVATE NOMINMAX WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0A00)
target_link_libraries(StormGateCore PRIVATE ws2_32.lib bcrypt.lib wininet.lib shell32.lib advapi32.lib iphlpapi.lib)
# Библиотеки берутся только из системной папки: подложенный рядом с программой файл с тем же именем не загрузится.
target_link_options(StormGateCore PRIVATE /DEPENDENTLOADFLAG:0x800 /DYNAMICBASE /HIGHENTROPYVA /NXCOMPAT)
target_include_directories(StormGateCore PRIVATE "${CMAKE_SOURCE_DIR}")

# Номер версии задаёт pubspec.yaml, его передаёт инструмент Flutter.
target_compile_definitions(StormGateCore PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(StormGateCore PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(StormGateCore PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(StormGateCore PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(StormGateCore PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Отпечаток ядра вшивается в помощника. Подменённый файл с правами администратора он не запустит.
set(CORE_FILE "${CMAKE_SOURCE_DIR}/core/sing-box.exe")
if(EXISTS "${CORE_FILE}")
  file(SHA256 "${CORE_FILE}" CORE_SHA256)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CORE_FILE}")
else()
  set(CORE_SHA256 "")
  message(WARNING "Нет windows/core/sing-box.exe. Скачайте ядро: tool/fetch_core.ps1. Без него соединение не включится.")
endif()
target_compile_definitions(StormGateCore PRIVATE "CORE_SHA256=\"${CORE_SHA256}\"")

# Pure unit tests: no network, VPN adapter, registry or system proxy changes.
add_executable(StormGateNativeProtocolTest "protocol_test.cpp")
target_compile_features(StormGateNativeProtocolTest PRIVATE cxx_std_17)
target_compile_options(StormGateNativeProtocolTest PRIVATE /W4 /WX /EHsc /utf-8)
