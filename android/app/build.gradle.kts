import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Clé de signature hors dépôt (même clé à chaque version, sinon Android refuse la mise à jour).
// GOALONG_COMPANION_SIGNING = chemin absolu d'un fichier properties : storeFile, storePassword, keyAlias, keyPassword.
// Sans cette variable : le debug prend la clé debug ordinaire, et l'APK release n'est pas produit (échec voulu).
val signingFile = providers.environmentVariable("GOALONG_COMPANION_SIGNING").orNull?.let(::File)?.takeIf { it.isFile }
val signingProps = signingFile?.let { f -> Properties().apply { f.inputStream().use { load(it) } } }

// Une release signée par la clé debug ne pourrait pas mettre à jour l'app installée : mieux vaut un échec net.
tasks.matching { it.name == "packageRelease" }.configureEach {
    // Valeur locale : l'action ne garde aucune référence au script (cache de configuration).
    val hasCompanionKey = signingProps != null
    doFirst {
        if (!hasCompanionKey) {
            throw GradleException("Release sans clé : donne GOALONG_COMPANION_SIGNING (voir android/README.md). Aucun APK release n'est produit.")
        }
    }
}

android {
    namespace = "ai.goalong.companion"
    compileSdk = 37

    defaultConfig {
        applicationId = "ai.goalong.companion"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
    }

    signingConfigs {
        if (signingProps != null) {
            create("companion") {
                storeFile = File(signingProps.getProperty("storeFile"))
                storePassword = signingProps.getProperty("storePassword")
                keyAlias = signingProps.getProperty("keyAlias")
                keyPassword = signingProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        getByName("debug") {
            if (signingProps != null) signingConfig = signingConfigs.getByName("companion")
        }
        getByName("release") {
            isMinifyEnabled = false
            signingConfig = if (signingProps != null) signingConfigs.getByName("companion") else signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    testOptions {
        unitTests.isReturnDefaultValues = true
        // Robolectric (captures d'écran rendues sur la JVM) a besoin des ressources de l'app.
        unitTests.isIncludeAndroidResources = true
        unitTests.all { test ->
            // Jars Android de Robolectric lus dans un dossier local (pas de téléchargement, pas de ~/.m2).
            providers.environmentVariable("ROBOLECTRIC_DEPS_DIR").orNull?.let {
                test.systemProperty("robolectric.offline", "true")
                test.systemProperty("robolectric.dependency.dir", it)
            }
            providers.environmentVariable("GOALONG_CAPTURES_DIR").orNull?.let { test.systemProperty("goalong.captures.dir", it) }
        }
    }
    packaging { resources { excludes += "/META-INF/{AL2.0,LGPL2.1}" } }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2025.06.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.1")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    // Scanner de QR de Google Play services : pas de permission caméra dans l'app.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    debugImplementation("androidx.compose.ui:ui-tooling")

    testImplementation("junit:junit:4.13.2")
    // org.json réel pour les tests JVM (android.jar n'a que des bouchons).
    testImplementation("org.json:json:20240303")
    // Captures de chaque écran (Robolectric, rendu natif) : sans émulateur.
    testImplementation("org.robolectric:robolectric:4.17")
    testImplementation(platform("androidx.compose:compose-bom:2025.06.01"))
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation("androidx.test:core:1.5.0")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
