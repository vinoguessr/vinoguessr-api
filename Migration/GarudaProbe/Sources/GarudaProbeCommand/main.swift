import Garuda
import GarudaProbe

if CommandLine.arguments.contains("--openapi") {
  print(makeApplication().openAPIJSON(probeInfo))
} else {
  // Probe keys are ephemeral and are never used by the production API.
  let verifier = try makeVerifier(key: JWTKey.generate(.EdDSA))
  makeApplication(verifier: verifier).run()
}
