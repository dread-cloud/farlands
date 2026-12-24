rootProject.name = "farlands"

dependencyResolutionManagement {
    repositories {
        maven("https://repo.papermc.io/repository/maven-public/") { name = "papermc" }
        maven("https://repo.opencollab.dev/main/") { name = "opencollab" } // Geyser's libraries
        mavenCentral()
    }
}

include("bridge", "plugin")
