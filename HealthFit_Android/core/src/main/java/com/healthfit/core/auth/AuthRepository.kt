package com.healthfit.core.auth

import com.google.firebase.auth.EmailAuthProvider
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseUser
import com.healthfit.core.model.UserProfile
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

interface AuthRepository {
    val currentUser: Flow<UserProfile?>
    suspend fun signInWithEmail(email: String, password: String): Result<UserProfile>
    suspend fun signUpWithEmail(email: String, password: String): Result<UserProfile>
    fun signOut()
    /** True when the account uses email/password (needs password to delete). */
    fun requiresPasswordForDeletion(): Boolean = true
}

class FirebaseAuthRepository(
    private val auth: FirebaseAuth = FirebaseAuth.getInstance(),
) : AuthRepository {

    override val currentUser: Flow<UserProfile?> = callbackFlow {
        val listener = FirebaseAuth.AuthStateListener { trySend(it.currentUser?.toProfile()) }
        auth.addAuthStateListener(listener)
        awaitClose { auth.removeAuthStateListener(listener) }
    }

    override suspend fun signInWithEmail(email: String, password: String): Result<UserProfile> = runCatching {
        val result = auth.signInWithEmailAndPassword(email.trim(), password).await()
        result.user?.toProfile() ?: error("Usuário nulo após login")
    }

    override suspend fun signUpWithEmail(email: String, password: String): Result<UserProfile> = runCatching {
        val result = auth.createUserWithEmailAndPassword(email.trim(), password).await()
        result.user?.toProfile() ?: error("Usuário nulo após cadastro")
    }

    override fun signOut() {
        auth.signOut()
    }

    override fun requiresPasswordForDeletion(): Boolean {
        val providers = auth.currentUser?.providerData?.map { it.providerId }.orEmpty()
        return providers.contains(EmailAuthProvider.PROVIDER_ID) || providers.isEmpty()
    }
}

private fun FirebaseUser.toProfile() = UserProfile(
    uid = uid,
    displayName = displayName.orEmpty(),
    email = email.orEmpty(),
)
