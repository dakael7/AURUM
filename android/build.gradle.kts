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
    project.evaluationDependsOn(":app")
}

/// AGP 8.0+ Compatibility Fix:
/// 1. Injects missing namespaces into legacy plugins.
/// 2. Strips the 'package' attribute from manifests to prevent build collisions.
/// 3. Aligns JVM targets for Java and Kotlin tasks to prevent compatibility errors.
subprojects {
    val fixPluginCompatibility = {
        if (project.hasProperty("android")) {
            val android = project.extensions.getByName("android")
            try {
                // 1. Handle Namespace Injection
                val getNamespace = android.javaClass.getMethod("getNamespace")
                val setNamespace = android.javaClass.getMethod("setNamespace", String::class.java)
                if (getNamespace.invoke(android) == null) {
                    setNamespace.invoke(android, "com.aurum.fix.${project.name.replace(":", ".")}")
                }

                // 2. Handle Manifest Package Attribute Removal
                val manifestFile = project.file("src/main/AndroidManifest.xml")
                if (manifestFile.exists()) {
                    val content = manifestFile.readText()
                    if (content.contains("package=")) {
                        val newContent = content.replace(Regex("""package="[^"]*""""), "")
                        manifestFile.writeText(newContent)
                    }
                }

                // 3. Force Java/Kotlin JVM Target Alignment (Java 17)
                val compileOptions = android.javaClass.getMethod("getCompileOptions").invoke(android)
                compileOptions.javaClass.getMethod("setSourceCompatibility", JavaVersion::class.java).invoke(compileOptions, JavaVersion.VERSION_17)
                compileOptions.javaClass.getMethod("setTargetCompatibility", JavaVersion::class.java).invoke(compileOptions, JavaVersion.VERSION_17)

                tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
                    compilerOptions {
                        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
                    }
                }
            } catch (e: Exception) {
                // Fail silently if methods are missing or file is read-only
            }
        }
    }

    if (state.executed) {
        fixPluginCompatibility()
    } else {
        afterEvaluate { fixPluginCompatibility() }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
