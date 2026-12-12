plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.oxygencode.oxygencode"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.oxygencode.oxygencode"
        // OxygenCode:proot/bootstrap 二进制执行要求 targetSdk<=28(Termux 生态惯例);
        // minSdk 26 = Android 8.0(需求文档 D7/D2)。
        minSdk = 26
        targetSdk = 28
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    lint {
        // targetSdk 28(proot 执行需要)会触发 ExpiredTargetSdkVersion 致命 lint;
        // 侧载分发无需 Google Play 目标级别检查。
        checkReleaseBuilds = false
        abortOnError = false
    }

    packaging {
        jniLibs {
            // 让系统把 jniLibs 的 .so 解压到 nativeLibraryDir 并设可执行位,
            // proot 需要直接 exec 该目录的 libproot.so(app 私有目录可能 noexec)。
            useLegacyPackaging = true
            // libproot.so 的 DT_NEEDED 已 patch 为 libtalloc.so,strip 会破坏 .dynstr。
            keepDebugSymbols += listOf(
                "**/libproot.so", "**/libproot-loader.so",
                "**/libtalloc.so", "**/libandroid-shmem.so",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
