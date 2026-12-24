subprojects {
    apply(plugin = "java")
    group = "dev.farlands"
    version = "0.1.0-SNAPSHOT"
    extensions.configure<JavaPluginExtension> {
        toolchain.languageVersion = JavaLanguageVersion.of(25)
    }
    tasks.withType<JavaCompile>().configureEach {
        options.encoding = "UTF-8"
        options.compilerArgs.add("-Xlint:all,-processing,-serial")
    }
    tasks.withType<Test>().configureEach { useJUnitPlatform() }
}
