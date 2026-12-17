allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    afterEvaluate {
        if (name == "jni") {
            extensions.configure<com.android.build.api.dsl.LibraryExtension> {
                ndkVersion = "30.0.16248370"
            }

            val termuxPrefix = System.getenv("PREFIX")?.takeIf { it.isNotBlank() }
            if (termuxPrefix != null) {
                val jniSource = project.file("../src")
                val nativeOutput = rootProject.layout.buildDirectory.dir("termux-jni")
                val buildTermuxJni by tasks.registering {
                    inputs.dir(jniSource)
                    outputs.dir(nativeOutput)
                    doLast {
                        val target = nativeOutput.get().dir("arm64-v8a").file("libdartjni.so").asFile
                        target.parentFile.mkdirs()
                        val compiler = file("$termuxPrefix/bin/aarch64-linux-android-clang")
                        val result = ProcessBuilder(
                            "$termuxPrefix/bin/bash", compiler.absolutePath,
                            "-shared", "-fPIC", "-DDART_SHARED_LIB",
                            "-I${jniSource.absolutePath}",
                            "-I${jniSource.resolve("include").absolutePath}",
                            "-I${jniSource.resolve("third_party").absolutePath}",
                            jniSource.resolve("dartjni.c").absolutePath,
                            jniSource.resolve("third_party/global_jni_env.c").absolutePath,
                            jniSource.resolve("include/dart_api_dl.c").absolutePath,
                            "-llog", "-Wl,-z,max-page-size=16384", "-o", target.absolutePath
                        ).redirectErrorStream(true).start()
                        val outputText = result.inputStream.bufferedReader().use { it.readText() }
                        check(result.waitFor() == 0) { "Termux JNI build failed:\n$outputText" }
                    }
                }
                extensions.configure<com.android.build.api.dsl.LibraryExtension> {
                    sourceSets.getByName("main").jniLibs.srcDir(nativeOutput.get().asFile)
                }
                tasks.matching { it.name.startsWith("configureCMake") || it.name.startsWith("buildCMake") }.configureEach { enabled = false }
                tasks.named("preBuild").configure { dependsOn(buildTermuxJni) }
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
