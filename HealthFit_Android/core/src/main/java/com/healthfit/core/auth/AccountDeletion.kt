package com.healthfit.core.auth

import android.content.Context
import com.google.firebase.auth.EmailAuthProvider
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseAuthRecentLoginRequiredException
import com.google.firebase.firestore.FirebaseFirestore
import kotlinx.coroutines.tasks.await

/**
 * Deletes the signed-in Firebase Auth user and their user-owned cloud docs.
 *
 * Safety for shared iOS/Android Firebase:
 * - Only touches `users/{uid}/**`, `userDirectory/{uid}`, and invites sent by this uid.
 * - Does **not** deploy/change rules, Functions, or other users' documents.
 * - Best-effort on optional collections so a missing path never blocks Auth deletion.
 */
object AccountDeletion {

    /** Subcollections under `users/{uid}` that iOS already owns. */
    private val userSubcollections = listOf(
        "workoutSessions",
        "workoutSheets",
        "dailyWellness",
        "wellnessMeta",
        "mealPlan",
        "mealPhotoAnalyses",
        "bodyEvolutionEvaluations",
        "bodyEvolutionMeta",
        "duoMemberships",
        "duoPendingInvites",
        "duoNotifications",
        "duoReadCursors",
        "duoJoinAccess",
        "settings",
        "bikeMeta",
        "climbingGear",
        "activeWorkout",
    )

    data class Result(
        val success: Boolean,
        val message: String? = null,
        val needsReauth: Boolean = false,
    )

    suspend fun deleteAccount(
        context: Context,
        password: String?,
    ): Result {
        clearLocalAppData(context)

        val auth = runCatching { FirebaseAuth.getInstance() }.getOrNull()
        val user = auth?.currentUser
        if (auth == null || user == null) {
            // Offline / already signed out — local wipe is enough for Play policy.
            return Result(success = true)
        }

        val uid = user.uid
        try {
            val email = user.email
            if (!password.isNullOrBlank() && !email.isNullOrBlank()) {
                val credential = EmailAuthProvider.getCredential(email, password)
                user.reauthenticate(credential).await()
            }

            deleteRemoteUserData(uid)
            user.delete().await()
            auth.signOut()
            return Result(success = true)
        } catch (e: FirebaseAuthRecentLoginRequiredException) {
            return Result(
                success = false,
                needsReauth = true,
                message = "Confirme a senha da conta para excluir.",
            )
        } catch (e: Exception) {
            return Result(
                success = false,
                message = e.message?.takeIf { it.isNotBlank() }
                    ?: "Não foi possível excluir a conta. Tente novamente.",
            )
        }
    }

    private suspend fun deleteRemoteUserData(uid: String) {
        val db = runCatching { FirebaseFirestore.getInstance() }.getOrNull() ?: return
        val userDoc = db.collection("users").document(uid)

        for (name in userSubcollections) {
            runCatching { deleteCollection(userDoc.collection(name)) }
        }
        runCatching { userDoc.delete().await() }
        runCatching { db.collection("userDirectory").document(uid).delete().await() }
        runCatching {
            val sent = db.collection("duoInvites").whereEqualTo("fromUid", uid).get().await()
            for (doc in sent.documents) {
                doc.reference.delete().await()
            }
        }
    }

    private suspend fun deleteCollection(
        collection: com.google.firebase.firestore.CollectionReference,
        pageSize: Long = 80,
    ) {
        while (true) {
            val snap = collection.limit(pageSize).get().await()
            if (snap.isEmpty) break
            for (doc in snap.documents) {
                doc.reference.delete().await()
            }
            if (snap.size() < pageSize) break
        }
    }

    private fun clearLocalAppData(context: Context) {
        runCatching {
            val prefs = context.getSharedPreferences("healthfit_prefs", Context.MODE_PRIVATE)
            prefs.edit().clear().apply()
        }
        runCatching {
            context.getSharedPreferences("healthfit", Context.MODE_PRIVATE).edit().clear().apply()
        }
        runCatching {
            val profileDir = java.io.File(context.filesDir, "profile")
            if (profileDir.exists()) profileDir.deleteRecursively()
        }
        runCatching {
            // Display name / constancy / local wellness keys often live in default prefs.
            context.getSharedPreferences(
                context.packageName + "_preferences",
                Context.MODE_PRIVATE,
            ).edit().clear().apply()
        }
    }
}
