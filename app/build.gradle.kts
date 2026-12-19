import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.gradle.api.artifacts.component.ModuleComponentIdentifier
import java.io.File
import java.util.zip.ZipFile

val isMyBoxTvBuild = providers.gradleProperty("MYBOX_TV_BUILD").map(String::toBoolean).getOrElse(false)
// Legacy Android 5.1 build (minSdk 22): Chaquopy requires minSdk 24+, so the
// Python spider engine is disabled there (stub pyLoader, no :pyramid module).
val isMyBoxLegacyBuild = libs.versions.minSdk.get().toInt() < 24
val myBoxAbi = providers.gradleProperty("MYBOX_ABI").orNull ?: if (isMyBoxTvBuild) "armeabi-v7a" else "arm64-v8a"

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
}

android {
    namespace = "com.github.avbox.osc"
    compileSdk = libs.versions.compileSdk.get().toInt()
    ndkVersion = libs.versions.ndk.get()

    defaultConfig {
        applicationId = "com.mengwei.mybox"
        minSdk = 22 // true legacy floor: D8 must emit dex 035 for Android 5.1 ART (dex 038 from minSdk 26 caused INSTALL_FAILED_DEXOPT on MiTV3).
        targetSdk = libs.versions.targetSdk.get().toInt()
        // Release workflow supplies version values; local debug keeps current defaults.
        versionCode = (project.findProperty("MYBOX_VERSION_CODE") as String?)?.toIntOrNull() ?: 100
        versionName = (project.findProperty("MYBOX_VERSION_NAME") as String?) ?: "1.0.0"
        buildConfigField("Boolean", "TV_MODE", isMyBoxTvBuild.toString())
        val tmdbKey = if (isMyBoxTvBuild) providers.environmentVariable("MYBOX_BUILTIN_TMDB_KEY").orElse("").get().trim() else ""
        require(tmdbKey.isEmpty() || tmdbKey.matches(Regex("[a-fA-F0-9]{32}"))) { "Invalid TMDB v3 key format" }
        buildConfigField("String", "TV_TMDB_KEY", "\"$tmdbKey\"")
        manifestPlaceholders["supportsPip"] = (!isMyBoxTvBuild).toString()
        manifestPlaceholders["tvOnly"] = isMyBoxTvBuild.toString()
        manifestPlaceholders["screenOrientation"] = if (isMyBoxTvBuild) "landscape" else "unspecified"
        manifestPlaceholders["launcherActivity"] = if (isMyBoxTvBuild) ".ui.tv.TvHomeActivity" else ".ui.MainActivity"
        manifestPlaceholders["launcherTheme"] = if (isMyBoxTvBuild) "@style/TvTheme" else "@style/AppTheme.Splash"
        manifestPlaceholders["appBanner"] = if (isMyBoxTvBuild) "@drawable/mybox_tv_banner" else "@mipmap/ic_launcher"
        multiDexEnabled = true
        ndk {
            abiFilters += setOf(myBoxAbi)
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
        resources {
            excludes += setOf("META-INF/DEPENDENCIES", "META-INF/beans.xml")
        }
    }

    androidResources {
        localeFilters += listOf("en", "zh", "zh-rCN", "b+zh+Hant", "zh-rTW", "zh-rHK")
    }

    sourceSets {
        if (isMyBoxTvBuild) getByName("test").java.directories += "src/tvTest/java"
        getByName("main") {
            java.directories += if (isMyBoxLegacyBuild) "src/legacy/java" else "src/python/java"
            if (isMyBoxTvBuild) java.directories += "src/tv/java"
            if (isMyBoxTvBuild) res.directories += "src/tv/res"
        }
    }

    signingConfigs {
        // Only create the release signing config when the complete private signing
        // material is supplied. Debug builds must never try to read a legacy JKS
        // from the repository or cast missing passwords to non-null strings.
        val releaseStorePath = project.findProperty("RELEASE_STORE_FILE") as String?
        val releaseStorePassword = project.findProperty("RELEASE_STORE_PASSWORD") as String?
        val releaseKeyAlias = project.findProperty("RELEASE_KEY_ALIAS") as String?
        val releaseKeyPassword = project.findProperty("RELEASE_KEY_PASSWORD") as String?
        val releaseStoreFile = releaseStorePath?.let { rootProject.file(it) }

        if (releaseStoreFile?.isFile == true &&
            !releaseStorePassword.isNullOrBlank() &&
            !releaseKeyAlias.isNullOrBlank() &&
            !releaseKeyPassword.isNullOrBlank()
        ) {
            create("release") {
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfigs.findByName("release")?.let { signingConfig = it }
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro", "proguard-python.pro")
        }
    }
    splits {
        abi {
            isEnable = false
        }
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    lint {
        checkReleaseBuilds = false
        abortOnError = false
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.isIncludeAndroidResources = true
    }
}
kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_21)
    }
}
ksp {
    arg("room.schemaLocation", "$projectDir/schemas")
}
androidComponents {
    onVariants { variant ->
        variant.outputs.forEach { output ->
            output.outputFileName.set("mybox_${variant.buildType}.apk")
        }
    }
}

dependencies {
    if (isMyBoxTvBuild) implementation(libs.androidx.leanback)
    api(fileTree("libs") { include("*.jar", "*.aar") })

    implementation(libs.nanohttpd)
    implementation(libs.cling.core)
    implementation(libs.cling.support)
    compileOnly(libs.cdi.api)
    compileOnly(libs.javax.inject)
    compileOnly(libs.javax.annotation.api)
    compileOnly(libs.javax.servlet.api)
    implementation(libs.androidx.appcompat)
    implementation(libs.androidx.media)
    implementation(libs.okhttp)
    implementation(libs.okhttp.dnsoverhttps)
    implementation(libs.kotlinx.coroutines.android)
    ksp(libs.androidx.room.compiler)
    implementation(libs.androidx.room.runtime)
    implementation(libs.androidx.sqlite.bundled)
    implementation(libs.okio)
    implementation(libs.gson)
    implementation(libs.autosize)
    implementation(libs.xstream) {
        exclude(group = "xmlpull", module = "xmlpull")
        exclude(group = "xpp3", module = "xpp3_min")
    }
    // MMKV 2.x intentionally drops 32-bit support. Keep phone builds on 2.x;
    // the dedicated TV armeabi-v7a build must use the 1.3.x LTS line.
    if (isMyBoxTvBuild && myBoxAbi == "armeabi-v7a") {
        implementation("com.tencent:mmkv:1.3.14")
    } else {
        implementation(libs.mmkv)
    }
    implementation(libs.danmaku.flame.master)

    implementation(libs.media3.exoplayer)
    implementation(libs.media3.exoplayer.dash)
    implementation(libs.media3.exoplayer.hls)
    implementation(libs.media3.exoplayer.rtsp)
    implementation(libs.media3.datasource)
    implementation(libs.media3.datasource.rtmp)
    implementation(libs.media3.database)
    implementation(libs.media3.ui)
    implementation(libs.media3.ffmpeg.decoder)
    implementation(libs.media3.effect)
    implementation(project(":quickjs"))
    if (!isMyBoxLegacyBuild) implementation(project(":pyramid"))

    implementation(libs.xx.permissions)
    implementation(libs.jsoup)
    implementation(libs.commons.io)
    implementation(libs.juniversalchardet)
    implementation(libs.zxing.core)
    implementation(libs.sardine) {
        exclude(group = "xpp3", module = "xpp3")
    }

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.foundation)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons.extended)
    implementation(libs.androidx.compose.ui.tooling.preview)
    debugImplementation(libs.androidx.compose.ui.tooling)
    implementation(libs.coil.compose)
    implementation(libs.coil.network.okhttp)
    implementation(libs.materialkolor)
    implementation(project(":libs:backdrop"))
    implementation(libs.capsule)

    coreLibraryDesugaring(libs.desugar.jdk.libs)

    testImplementation(libs.junit)

    testImplementation(platform(libs.androidx.compose.bom))
    testImplementation(libs.androidx.compose.ui.test.junit4)
    testImplementation(libs.androidx.compose.ui.test.manifest)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.androidx.test.ext.junit)
}

configurations.configureEach {
    exclude(group = "io.antmedia", module = "rtmp-client")
}




// Legacy Android 5.1: library AARs declare minSdk 23-26, so manifest merger
// needs tools:overrideLibrary listing every library package. Hand-maintained
// lists kept missing entries; generate the complete list from the actual
// resolved dependency AAR manifests before any manifest-processing task runs.
val generateLegacyOverrideLibrary by tasks.registering {
    doLast {
        val packages = sortedSetOf<String>()
        val packageRegex = Regex("""package\s*=\s*"([^"]+)"""")
        fun scanAar(file: File) {
            runCatching {
                ZipFile(file).use { zip ->
                    val entry = zip.getEntry("AndroidManifest.xml") ?: return@use
                    val text = zip.getInputStream(entry).bufferedReader().readText()
                    packageRegex.find(text)?.groupValues?.get(1)?.let { packages += it }
                }
            }
        }
        // Do NOT use resolvedConfiguration.resolvedArtifacts: resolving the
        // whole runtime classpath hits variant ambiguity on the local
        // project modules (:backdrop, :quickjs). An artifactView limited to
        // external-module AAR artifacts, lenient, avoids selecting project
        // variants entirely.
        listOf("releaseRuntimeClasspath", "debugRuntimeClasspath").forEach { name ->
            runCatching {
                configurations.findByName(name)?.incoming?.artifactView {
                isLenient = true
                attributes {
                    attribute(
                        org.gradle.api.attributes.Attribute.of("artifactType", String::class.java),
                        "aar"
                    )
                }
                componentFilter { it is ModuleComponentIdentifier }
                }?.files?.forEach { if (it.extension == "aar") scanAar(it) }
            }.onFailure { logger.lifecycle("legacy overrideLibrary: artifactView $name skipped: ${it.message}") }
        }
        // Supplement from the Gradle cache: every AAR actually downloaded for
        // this build. Extra package names in overrideLibrary are harmless,
        // missing ones fail manifest merger, so completeness wins.
        val gradleCache = File(gradle.gradleUserHomeDir, "caches/modules-2/files-2.1")
        if (gradleCache.isDirectory) {
            gradleCache.walkTopDown()
                .filter { it.isFile && it.extension == "aar" }
                .forEach { scanAar(it) }
        }
        fileTree("libs") { include("*.aar") }.forEach { scanAar(it) }
        check(packages.isNotEmpty()) { "No library packages found for overrideLibrary" }
        val manifestFile = file("src/main/AndroidManifest.xml")
        val text = manifestFile.readText()
        val usesSdk = """<uses-sdk tools:overrideLibrary="${packages.joinToString(",")}" />"""
        val updated = if (Regex("""<uses-sdk[^>]*/>""").containsMatchIn(text)) {
            text.replace(Regex("""<uses-sdk[^>]*/>"""), usesSdk)
        } else {
            text.replaceFirst(Regex("""(<manifest[^>]*>)"""), "$1\n    $usesSdk")
        }
        if (updated != text) manifestFile.writeText(updated)
        logger.lifecycle("legacy overrideLibrary: ${packages.size} library packages")
    }
}
tasks.matching { it.name.startsWith("process") && it.name.contains("Manifest") }
    .configureEach { dependsOn(generateLegacyOverrideLibrary) }
