package com.healthfit.android

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import com.healthfit.android.ui.home.HolidayTheme

/**
 * Alterna o ícone do launcher entre o padrão e o natalino (gorro),
 * como o iOS faz com AppIconChristmas na temporada 30/11–06/01.
 */
object HolidayLauncherIcon {
    /** Nomes absolutos (namespace), independentes do applicationId `.debug`. */
    private const val DefaultAlias = "com.healthfit.android.LauncherDefault"
    private const val ChristmasAlias = "com.healthfit.android.LauncherChristmas"

    fun sync(context: Context) {
        val pm = context.packageManager
        val christmas = HolidayTheme.isActive()
        // Ativa o natalino primeiro na temporada para o launcher não ficar sem ícone.
        if (christmas) {
            setEnabled(pm, context, ChristmasAlias, enabled = true)
            setEnabled(pm, context, DefaultAlias, enabled = false)
        } else {
            setEnabled(pm, context, DefaultAlias, enabled = true)
            setEnabled(pm, context, ChristmasAlias, enabled = false)
        }
    }

    private fun setEnabled(
        pm: PackageManager,
        context: Context,
        className: String,
        enabled: Boolean,
    ) {
        val component = ComponentName(context.packageName, className)
        val newState = if (enabled) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        } else {
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        }
        val current = pm.getComponentEnabledSetting(component)
        if (current == newState) return
        // Don't kill the app when toggling the current launcher alias.
        pm.setComponentEnabledSetting(
            component,
            newState,
            PackageManager.DONT_KILL_APP,
        )
    }
}
