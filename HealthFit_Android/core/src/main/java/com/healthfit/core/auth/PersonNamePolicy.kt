package com.healthfit.core.auth

/**
 * Nome de pessoa (cadastro / apelido). Rejeita códigos tipo `57Ctdk`.
 */
object PersonNamePolicy {
    const val MinLength = 2
    const val MaxLength = 60

    const val FailureMessage =
        "Use um nome real (somente letras). Exemplos: Berg, Ana Silva. Códigos como 57Ctdk não são válidos."

    fun isValid(raw: String): Boolean {
        val name = raw.trim()
        if (name.length !in MinLength..MaxLength) return false
        if (name.contains("  ")) return false

        var letterCount = 0
        for ((index, ch) in name.withIndex()) {
            val ok = ch.isLetter() || ch.isWhitespace() || ch == '-' || ch == '\'' || ch == '’'
            if (!ok) return false
            if (ch.isLetter()) letterCount++
            if (index == 0 && !ch.isLetter()) return false
        }
        return letterCount >= MinLength
    }
}
