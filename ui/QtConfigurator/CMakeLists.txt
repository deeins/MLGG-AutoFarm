cmake_minimum_required(VERSION 3.21)
project(AutoFarmConfigurator LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Widgets)

qt_add_executable(AutoFarmConfigurator WIN32
    src/main.cpp
    src/MainWindow.cpp
    src/MainWindow.h
    src/Config.cpp
    src/Config.h
    src/Catalog.cpp
    src/Catalog.h
    src/I18n.cpp
    src/I18n.h
    src/ScoringClient.cpp
    src/ScoringClient.h
    src/ScoringModel.cpp
    src/ScoringModel.h
    src/ScoringPage.cpp
    src/ScoringPage.h
    src/ScoringDelegate.cpp
    src/ScoringDelegate.h
    src/ConnectDialog.cpp
    src/ConnectDialog.h
    src/UpdateDialog.cpp
    src/UpdateDialog.h
)

qt_add_resources(AutoFarmConfigurator "theme"
    PREFIX "/"
    FILES
        res/theme.qss
)

target_link_libraries(AutoFarmConfigurator PRIVATE Qt6::Widgets)

if(WIN32)
    # WM_NCHITTEST 无边框窗口缩放需要 GetWindowRect 等 Win32 API
    target_link_libraries(AutoFarmConfigurator PRIVATE user32)
endif()

if(MSVC)
    target_compile_options(AutoFarmConfigurator PRIVATE /utf-8)
endif()
