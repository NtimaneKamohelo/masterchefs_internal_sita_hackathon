# Re-apply after `flutter pub get` if :firebase_auth:compileDebugKotlin fails with
# unresolved reference 'FlutterFirebaseMultiFactor' (circular Kotlin BTAPI compile).
$ErrorActionPreference = 'Stop'
$pubCache = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { 'D:\FlutterCache' }
$authRoot = Join-Path $pubCache 'hosted\pub.dev'
$pkg = Get-ChildItem $authRoot -Directory -Filter 'firebase_auth-7.*' |
  Sort-Object Name -Descending |
  Select-Object -First 1
if (-not $pkg) { throw 'firebase_auth 7.x not found in pub cache' }

$kotlinDir = Join-Path $pkg.FullName 'android\src\main\kotlin\io\flutter\plugins\firebase\auth'
$cacheFile = Join-Path $kotlinDir 'MultiFactorCache.kt'
$exceptionFile = Join-Path $kotlinDir 'FlutterFirebaseAuthPluginException.kt'
$multiFactorFile = Join-Path $kotlinDir 'FlutterFirebaseMultiFactor.kt'

@'
/*
 * Local build workaround: shared MFA maps live here so
 * FlutterFirebaseAuthPluginException does not form a circular
 * reference with FlutterFirebaseMultiFactor under Kotlin BTAPI.
 */
package io.flutter.plugins.firebase.auth

import com.google.firebase.auth.MultiFactor
import com.google.firebase.auth.MultiFactorAssertion
import com.google.firebase.auth.MultiFactorResolver
import com.google.firebase.auth.MultiFactorSession

object MultiFactorCache {
  val multiFactorUserMap: MutableMap<String, MutableMap<String, MultiFactor>> = HashMap()
  val multiFactorSessionMap: MutableMap<String, MultiFactorSession> = HashMap()
  val multiFactorResolverMap: MutableMap<String, MultiFactorResolver> = HashMap()
  val multiFactorAssertionMap: MutableMap<String, MultiFactorAssertion> = HashMap()
}
'@ | Set-Content -Path $cacheFile -Encoding UTF8

$exception = Get-Content $exceptionFile -Raw
$exception = $exception -replace 'FlutterFirebaseMultiFactor\.multiFactorSessionMap', 'MultiFactorCache.multiFactorSessionMap'
$exception = $exception -replace 'FlutterFirebaseMultiFactor\.multiFactorResolverMap', 'MultiFactorCache.multiFactorResolverMap'
Set-Content -Path $exceptionFile -Value $exception -Encoding UTF8

$multi = Get-Content $multiFactorFile -Raw
if ($multi -notmatch 'MultiFactorCache\.multiFactorUserMap') {
  $multi = $multi -replace '(?s)  companion object \{.*?  \}\r?\n\}', @'
  companion object {
    val multiFactorUserMap
      get() = MultiFactorCache.multiFactorUserMap
    val multiFactorSessionMap
      get() = MultiFactorCache.multiFactorSessionMap
    val multiFactorResolverMap
      get() = MultiFactorCache.multiFactorResolverMap
    val multiFactorAssertionMap
      get() = MultiFactorCache.multiFactorAssertionMap
  }
}
'@
  Set-Content -Path $multiFactorFile -Value $multi -Encoding UTF8
}

Write-Host "Patched $($pkg.Name) at $kotlinDir"
