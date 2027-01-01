import java.util.Properties

plugins {
    id("com.android.application")
    // Плагин Flutter подключается после плагина Android.
    id("dev.flutter.flutter-gradle-plugin")
}

// В CI сборка всегда с отладочной подписью; релизный ключ используется только отдельной задачей после сборки.
// key.properties оставлен для явной локальной подписи владельцем; пробная сборка CI его не использует.
val signing = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

val core = file("libs/libbox.aar")
if (!core.exists()) {
    logger.warn("Нет android/app/libs/libbox.aar. Соберите ядро: tool/build_libbox.sh")
}

android {
    namespace = "app.stormgate.client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.stormgate.client"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signing.isNotEmpty()) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    // Файл скачивают напрямую, поэтому библиотеки ядра в нём сжаты: загрузка заметно меньше.
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // Отдельный файл для arm64. Номер сборки у него тот же, что у универсального: они заменяют друг друга
            // при обновлении. Ключ --split-per-abi номер меняет, и универсальный файл поверх уже не поставить.
            if (project.findProperty("target-platform") == "android-arm64") {
                excludes += setOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**")
            }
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

dependencies {
    implementation(files(core))
}
