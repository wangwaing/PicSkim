cmake_minimum_required(VERSION 3.24)
if(APPLE)
  set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "M-series only" FORCE)
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS VERSION)
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION" picskim_version LIMIT_COUNT 1)
project(PicSkim VERSION ${picskim_version} LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
if(APPLE)
  find_package(Qt6 6.9 REQUIRED COMPONENTS Widgets Concurrent Svg Test)
else()
  find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Concurrent Svg Test)
endif()
add_library(viewer STATIC src/catalog.cpp src/imagecanvas.cpp src/imagelistmodel.cpp src/mainwindow.cpp)
target_include_directories(viewer PUBLIC src)
target_link_libraries(viewer PUBLIC Qt6::Widgets Qt6::Concurrent Qt6::Svg)
qt_add_executable(PicSkim MACOSX_BUNDLE WIN32 src/main.cpp)
target_link_libraries(PicSkim PRIVATE viewer)
target_compile_definitions(PicSkim PRIVATE PICSKIM_VERSION="${PROJECT_VERSION}")
set_target_properties(PicSkim PROPERTIES
  MACOSX_BUNDLE_GUI_IDENTIFIER "local.lightview.viewer"
  MACOSX_BUNDLE_BUNDLE_NAME "影见 PicSkim"
  MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
  MACOSX_BUNDLE_BUNDLE_VERSION "13"
)
if(APPLE)
  enable_language(OBJCXX)
  set(SPARKLE_ROOT "$ENV{SPARKLE_ROOT}" CACHE PATH "Extracted Sparkle 2.10.1 SDK")
  find_library(SPARKLE_FRAMEWORK Sparkle PATHS "${SPARKLE_ROOT}" NO_DEFAULT_PATH REQUIRED)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS macos/update-public-key.txt)
  file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/macos/update-public-key.txt" PICSKIM_UPDATE_PUBLIC_KEY LIMIT_COUNT 1)
  target_sources(viewer PRIVATE src/macimageio.cpp src/macimagecard.mm src/macwindowchrome.mm)
  set_source_files_properties(src/macimagecard.mm src/macwindowchrome.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
  target_link_libraries(viewer PRIVATE "-framework ImageIO" "-framework CoreFoundation" "-framework CoreGraphics" "-framework AppKit" "-framework MapKit" "-framework QuartzCore")
  set_target_properties(viewer PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED TRUE)
  target_sources(PicSkim PRIVATE src/macupdater.mm src/macassociations.mm)
  set_source_files_properties(src/macupdater.mm src/macassociations.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
  target_link_libraries(PicSkim PRIVATE "${SPARKLE_FRAMEWORK}" "-framework AppKit"
    "-framework CoreServices" "-framework UniformTypeIdentifiers")
  set_target_properties(PicSkim PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/macos/Info.plist.in"
    BUILD_RPATH "@executable_path/../Frameworks"
    OBJCXX_STANDARD 17
    OBJCXX_STANDARD_REQUIRED TRUE
  )
  add_custom_command(TARGET PicSkim POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_BUNDLE_DIR:PicSkim>/Contents/Frameworks"
    COMMAND /usr/bin/ditto "${SPARKLE_FRAMEWORK}" "$<TARGET_BUNDLE_DIR:PicSkim>/Contents/Frameworks/Sparkle.framework"
    VERBATIM
  )
  set(picskim_icon_dir "${CMAKE_CURRENT_SOURCE_DIR}/macos/icon-resources")
  set(picskim_icon_resources "${picskim_icon_dir}/Assets.car" "${picskim_icon_dir}/PicSkim.icns")
  set_source_files_properties(${picskim_icon_resources} PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
  target_sources(PicSkim PRIVATE ${picskim_icon_resources})
  set_target_properties(PicSkim PROPERTIES MACOSX_BUNDLE_ICON_FILE "PicSkim")
endif()
include(CTest)
if(BUILD_TESTING)
  qt_add_executable(viewer_tests tests/viewer_tests.cpp)
  target_link_libraries(viewer_tests PRIVATE viewer Qt6::Test)
  add_test(NAME viewer_tests COMMAND viewer_tests -platform offscreen)
endif()
