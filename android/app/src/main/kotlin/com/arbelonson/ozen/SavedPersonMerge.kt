package com.arbelonson.ozen

import com.arbelonson.ozen.core.tr

internal object SavedPersonMerge {
    fun target(renaming: String?, to: String, savedNames: Collection<String>): String? {
        val wanted = to.trim().lowercase()
        if (wanted.isEmpty()) return null
        val others = savedNames.filter { it != renaming }
        return others.firstOrNull { it == to } ?: others.firstOrNull { it.trim().lowercase() == wanted }
    }

    fun destination(renaming: String?, to: String, savedNames: Collection<String>): String =
        target(renaming, to, savedNames) ?: to.trim()

    fun submitted(typed: String, savedNames: Collection<String>): String =
        if (typed in savedNames) typed else typed.trim()

    fun isChosen(saved: String, typed: String, savedNames: Collection<String>, renaming: String? = null): Boolean =
        saved == destination(renaming, submitted(typed, savedNames), savedNames)

    fun isSamePerson(first: String, second: String): Boolean {
        val wanted = first.trim().lowercase()
        return wanted.isNotEmpty() && wanted == second.trim().lowercase()
    }

    fun asksBeforeRenaming(oldName: String, newName: String): Boolean = !isSamePerson(oldName, newName)

    fun question(target: String): Pair<String, String> {
        val name = target.trim()
        return tr("למזג עם %1?", "Merge with %1?", listOf(name)) to
            tr("השם %1 כבר שמור. שני הקולות יוצגו תחת השם הזה, גם בשיחות קודמות.", "%1 is already saved. Both voices will then be shown under that one name, including in past conversations.", listOf(name))
    }
}
