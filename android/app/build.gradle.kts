import java.net.URI
import java.security.MessageDigest
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// dart_duckdb 1.4.2's built-in task requests a nonexistent 1.4.1 release.
val nativeDbs = layout.buildDirectory.dir("duckdb")
val duckDbCache = layout.buildDirectory.dir("duckdb-cache")
val prepareDuckDb by tasks.registering {
    outputs.dir(nativeDbs)
    val checksums = mapOf(
        "arm64-v8a" to "7e7b5ef8571ebac40292e3371b6fe56063d6ec75499448556fcd9542b92c7b94"
    )
    inputs.property("nativeDigests", checksums)
    doLast {
        checksums.forEach { (abi, expected) ->
            val name = "libduckdb-android_$abi.zip"
            val archive = duckDbCache.get().file(name).asFile
            val url = URI("https://github.com/TigerEyeLabs/duckdb-dart/releases/download/v1.4.2/$name").toURL()
            archive.parentFile.mkdirs()
            if (!archive.isFile) {
                url.openStream().use { input -> archive.outputStream().use { input.copyTo(it) } }
            }
            val sha = MessageDigest.getInstance("SHA-256").digest(archive.readBytes()).joinToString("") { "%02x".format(it) }
            check(sha == expected) { "DuckDB checksum mismatch for $abi" }
            copy { from(zipTree(archive)); include("libduckdb.so"); into(nativeDbs.get().dir(abi)) }
            check(nativeDbs.get().file("$abi/libduckdb.so").asFile.isFile)
        }
    }
}
tasks.named("preBuild").configure { dependsOn(prepareDuckDb) }
project(":dart_duckdb").tasks.matching { it.name == "downloadAndExtractDuckDB" }.configureEach { enabled = false }

val windows = System.getProperty("os.name").startsWith("Windows")
val host = when {
    windows -> "windows-x86_64"
    System.getProperty("os.name").startsWith("Mac") -> "darwin-x86_64"
    else -> "linux-x86_64"
}
val androidNdkVersion = "30.0.16248370"
val ndkRoot = androidComponents.sdkComponents.sdkDirectory.map {
    it.dir("ndk/$androidNdkVersion/toolchains/llvm/prebuilt/$host/bin")
}
val termuxBin = System.getenv("PREFIX")?.let { file("$it/bin") }
tasks.matching { it.name == "stripReleaseDebugSymbols" }.configureEach {
    doLast {
        val strip = termuxBin?.resolve("llvm-strip")?.takeIf { it.isFile }
            ?: ndkRoot.get().file("llvm-strip").asFile
        val libraries = layout.buildDirectory
            .dir("intermediates/stripped_native_libs/release/stripReleaseDebugSymbols/out/lib/arm64-v8a")
            .get().asFile
        if (libraries.isDirectory) {
            libraries.listFiles { file -> file.extension == "so" }?.forEach { library ->
                val process = ProcessBuilder(strip.absolutePath, "--strip-unneeded", library.absolutePath)
                    .redirectErrorStream(true).start()
                val outputText = process.inputStream.bufferedReader().use { it.readText() }
                check(process.waitFor() == 0) { "Failed to strip debug symbols from ${library.name}:\n$outputText" }
            }
        }
    }
}
val prepareNodeBridge by tasks.registering {
    val source = file("src/main/cpp/node_bridge.c")
    val output = layout.buildDirectory.dir("nodebridge/arm64-v8a")
    inputs.file(source)
    inputs.property("bridgeLinkMode", "android-api-26-dynamic-libc-16kb-v3")
    inputs.property("androidNdkVersion", androidNdkVersion)
    outputs.dir(output)
    doLast {
        val ndkPrebuilt = androidComponents.sdkComponents.sdkDirectory.get()
            .dir("ndk/$androidNdkVersion/toolchains/llvm/prebuilt/$host").asFile
        val sysroot = ndkPrebuilt.resolve("sysroot")
        // The NDK host clang cannot execute on ARM64 Termux. Use its native
        // clang with NDK API stubs and no compiler-provided libc startup code.
        // This keeps bionic dynamically linked instead of embedding it in JNI.
        val termuxClang = termuxBin?.resolve("clang")?.takeIf { it.isFile }
        val compiler = termuxClang ?: ndkPrebuilt.resolve("bin/clang")
        val apiLibs = sysroot.resolve("usr/lib/aarch64-linux-android/26")
        val bridge = output.get().file("libnodebridge.so").asFile
        bridge.parentFile.mkdirs()
        val arguments = mutableListOf(compiler.absolutePath)
        if (termuxClang != null) arguments.add("--no-default-config")
        arguments.addAll(listOf(
            "--target=aarch64-linux-android26", "--sysroot=${sysroot.absolutePath}",
            "-resource-dir=${ndkPrebuilt.resolve("lib/clang/21").absolutePath}",
            "-std=c11", "-fPIC", "-shared", "-nostdlib", "-O2", source.absolutePath,
            "-Wl,-z,max-page-size=16384", "-Wl,-z,common-page-size=16384",
            "-L${apiLibs.absolutePath}", "-Wl,-soname,libnodebridge.so",
            "-llog", "-ldl", "-lc", "-o", bridge.absolutePath
        ))
        val process = ProcessBuilder(arguments).redirectErrorStream(true).start()
        val outputText = process.inputStream.bufferedReader().use { it.readText() }
        check(process.waitFor() == 0) { "Node JNI bridge build failed:\n$outputText" }
        check(bridge.length() < 100 * 1024) { "Node JNI bridge unexpectedly contains static runtime code (${bridge.length()} bytes)" }
        val readelf = termuxBin?.resolve("llvm-readelf")?.takeIf { it.isFile }
            ?: ndkPrebuilt.resolve("bin/llvm-readelf").takeIf { it.isFile }
            ?: error("llvm-readelf is required to verify the Node JNI bridge")
        val verify = ProcessBuilder(readelf.absolutePath, "-d", bridge.absolutePath).redirectErrorStream(true).start()
        val elf = verify.inputStream.bufferedReader().use { it.readText() }
        check(verify.waitFor() == 0 && elf.contains("Shared library: [libc.so]") &&
            elf.contains("Shared library: [libdl.so]") && elf.contains("Shared library: [liblog.so]")) {
            "Node JNI bridge must dynamically link Android libc, libdl and liblog:\n$elf"
        }
    }
}
tasks.named("preBuild").configure { dependsOn(prepareNodeBridge) }

android {
    sourceSets["main"].jniLibs.srcDir("src/main/jniLibs")
    sourceSets["main"].jniLibs.srcDir(layout.buildDirectory.dir("nodebridge").get().asFile)
    packaging.jniLibs.excludes.addAll(listOf("**/armeabi-v7a/**", "**/x86_64/**", "**/x86/**"))
    sourceSets["main"].jniLibs.srcDir(nativeDbs.get().asFile)
    namespace = "local.tvx.tvx_pro"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = androidNdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_17)
        }
    }

    defaultConfig {
        ndk { abiFilters.add("arm64-v8a") }
        applicationId = "local.tvx.tvx_pro"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            ndk {
                debugSymbolLevel = "NONE"
            }
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.javascriptengine:javascriptengine:1.0.0")
}
