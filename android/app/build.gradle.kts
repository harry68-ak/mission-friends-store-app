plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "app.missionfriends"
    // permission_handler_android(permission_handler 13.1.1)가 37 이상을 요구한다(2026-12-24 첫 빌드 실패). targetSdk는 Flutter 기본 그대로.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 정식 앱 식별자 — 확정·변경 불가(화면정의서 통화·메신저 v1.0 5장, 2026-12-24). 아이폰 Bundle ID와 같다.
        applicationId = "app.missionfriends"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // 올리기 키(구글 플레이 업로드 키)는 저장소에 두지 않는다 — 코드매직이 빌드 때 넣어 주는 환경 값(CM_KEYSTORE_PATH 등,
    // codemagic.yaml android_signing)으로만 서명한다. 값이 없으면(개발 PC) 디버그 키로 서명 — 그 파일은 스토어에 올릴 수 없다.
    val uploadKeystore = System.getenv("CM_KEYSTORE_PATH")
    signingConfigs {
        if (uploadKeystore != null) {
            create("upload") {
                storeFile = file(uploadKeystore)
                storePassword = System.getenv("CM_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("CM_KEY_ALIAS")
                keyPassword = System.getenv("CM_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (uploadKeystore != null) signingConfigs.getByName("upload") else signingConfigs.getByName("debug")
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
