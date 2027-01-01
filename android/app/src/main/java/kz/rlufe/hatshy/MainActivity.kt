package kz.rlufe.hatshy

import android.Manifest
import android.content.Intent
import android.provider.Settings
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                val mic = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
                Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Text("Хатшы", style = MaterialTheme.typography.headlineMedium)
                    Button(onClick = { mic.launch(Manifest.permission.RECORD_AUDIO) }) { Text("Разрешить микрофон") }
                    var status by remember { mutableStateOf(if (ModelStore.isInstalled(applicationContext)) "Модель скачана" else "Модель не скачана") }
                    Button(onClick = {
                        status = "Скачиваю…"
                        Thread { status = runCatching { ModelStore.download(applicationContext); "Модель скачана" }.getOrElse { "Ошибка: ${it.message}" } }.start()
                    }) { Text("Скачать модель (463 МБ)") }
                    Text(status)
                    Button(onClick = { startActivity(Intent(Settings.ACTION_INPUT_METHOD_SETTINGS)) }) { Text("Включить клавиатуру «Хатшы»") }
                }
            }
        }
    }
}
