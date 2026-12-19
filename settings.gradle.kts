import org.gradle.api.initialization.resolve.RepositoriesMode

pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
        maven("https://jitpack.io")
        maven("https://maven.aliyun.com/repository/public")
        maven("https://maven.aliyun.com/repository/releases")
    }
    resolutionStrategy {
        eachPlugin {
            if (requested.id.id == "com.chaquo.python") {
                useModule("com.chaquo.python:gradle:${requested.version}")
            }
        }
    }
}

dependencyResolutionManagement {
    repositoriesMode = RepositoriesMode.FAIL_ON_PROJECT_REPOS
    repositories {
        google()
        mavenCentral()
        maven("http://4thline.org/m2") {
            isAllowInsecureProtocol = true
        }
        maven("https://jitpack.io")
        maven("https://maven.aliyun.com/repository/public")
        maven("https://maven.aliyun.com/repository/releases")
    }
}

rootProject.name = "AVBox"
include(":app")
include(":quickjs")
// Chaquopy requires minSdk 24+. On the legacy (Android 5.1, minSdk 22) build
// the Python spider module is excluded entirely; JS/JAR/采集站 remain.
val myBoxMinSdk = Regex("""(?m)^minSdk\s*=\s*"(\d+)"""")
    .find(file("gradle/libs.versions.toml").readText())
    ?.groupValues?.get(1)?.toIntOrNull() ?: 24
if (myBoxMinSdk >= 24) {
    include(":pyramid")
}
include(":libs:backdrop")
