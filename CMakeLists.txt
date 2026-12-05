cmake_minimum_required(VERSION 3.24)
if(APPLE)
  set(CMAKE_OSX_ARCHITECTURES arm64 CACHE STRING "M-series only" FORCE)
  set(CMAKE_OSX_DEPLOYMENT_TARGET "27.2" CACHE STRING "Minimum macOS")
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS VERSION)
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION" picskim_version LIMIT_COUNT 1)
project(PicSkim VERSION ${picskim_version} LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(CTest)
if(APPLE)
  enable_language(OBJCXX)
  set(SPARKLE_ROOT "$ENV{SPARKLE_ROOT}" CACHE PATH "Extracted Sparkle 2.10.1 SDK")
  find_library(SPARKLE_FRAMEWORK Sparkle PATHS "${SPARKLE_ROOT}" NO_DEFAULT_PATH REQUIRED)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS macos/update-public-key.txt)
  file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/macos/update-public-key.txt" PICSKIM_UPDATE_PUBLIC_KEY LIMIT_COUNT 1)
  add_library(native_viewer STATIC
    macos/native/Viewer.mm macos/native/Canvas.mm macos/native/Images.mm
    macos/native/LegacyRaster.mm macos/native/PhotoCard.mm)
  target_include_directories(native_viewer PUBLIC macos/native)
  target_compile_options(native_viewer PRIVATE -fobjc-arc)
  target_link_libraries(native_viewer PUBLIC "-framework AppKit" "-framework ImageIO" "-framework MapKit"
    "-framework CoreLocation" "-framework QuartzCore" "-framework UniformTypeIdentifiers")
  set_target_properties(native_viewer PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED TRUE)
  add_executable(PicSkim MACOSX_BUNDLE macos/native/Application.mm)
  target_compile_options(PicSkim PRIVATE -fobjc-arc)
  target_link_libraries(PicSkim PRIVATE native_viewer "${SPARKLE_FRAMEWORK}" "-framework CoreServices")
  set_target_properties(PicSkim PROPERTIES
    MACOSX_BUNDLE_GUI_IDENTIFIER "local.lightview.viewer"
    MACOSX_BUNDLE_BUNDLE_NAME "影见 PicSkim"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
    MACOSX_BUNDLE_BUNDLE_VERSION "14"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/macos/Info.plist.in"
    MACOSX_BUNDLE_ICON_FILE "PicSkim"
    BUILD_RPATH "@executable_path/../Frameworks"
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_RPATH "@executable_path/../Frameworks"
    OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED TRUE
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
  if(BUILD_TESTING)
    add_executable(native_image_tests tests/native_image_tests.mm)
    target_compile_options(native_image_tests PRIVATE -fobjc-arc)
    set_target_properties(native_image_tests PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED TRUE)
    target_link_libraries(native_image_tests PRIVATE native_viewer)
    add_test(NAME native_image_tests COMMAND native_image_tests)
  endif()
else()
  set(CMAKE_AUTOMOC ON)
  find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Concurrent Svg Test)
  add_library(viewer STATIC src/catalog.cpp src/imagecanvas.cpp src/imagelistmodel.cpp src/mainwindow.cpp)
  target_include_directories(viewer PUBLIC src)
  target_link_libraries(viewer PUBLIC Qt6::Widgets Qt6::Concurrent Qt6::Svg)
  qt_add_executable(PicSkim WIN32 src/main.cpp)
  target_link_libraries(PicSkim PRIVATE viewer)
  target_compile_definitions(PicSkim PRIVATE PICSKIM_VERSION="${PROJECT_VERSION}")
  if(BUILD_TESTING)
    qt_add_executable(viewer_tests tests/viewer_tests.cpp)
    target_link_libraries(viewer_tests PRIVATE viewer Qt6::Test)
    add_test(NAME viewer_tests COMMAND viewer_tests -platform offscreen)
  endif()
endif()
