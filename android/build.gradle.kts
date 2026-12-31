allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

// Инструмент Flutter ищет готовые файлы в общей папке build в корне проекта.
val sharedBuild: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(sharedBuild)

subprojects {
    project.layout.buildDirectory.value(sharedBuild.dir(project.name))
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
