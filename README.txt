JESSY-WORKER IMAGE (ReActor-Faceswap) - WAS IST DAS?
===================================================
Dieser Ordner baut dein EIGENES Docker-Image fuer den RunPod-ComfyUI-Endpoint:
gleicher Worker wie jetzt (runpod/worker-comfyui:5.10.0), aber mit ReActor
(Face-Swap), IPAdapter FaceID PlusV2 (dein bisheriges Verfahren als Fallback)
und CodeFormer (Gesichts-Schaerfung nach dem Swap) + allen noetigen Modellen
schon dringebacken. Deine Checkpoints kommen weiterhin vom Network Volume.

INHALT
- Dockerfile            der komplette Bauplan (keine Secrets, nur offentliche
                        Modell-Downloads von HuggingFace + Codeberg)
- .github/workflows/build-image.yml
                        GitHub Action: baut das Image automatisch und schiebt
                        es zu ghcr.io/DEIN-NAME/REPO-NAME:latest

SO GEHT'S (Details: Phase-J3.7-Anleitung, Teil A Option 2)
1. Neues GitHub-Repo anlegen (public, Name klein, z.B. "jessy-worker").
2. Diesen Ordner dort reinschieben (git push, Befehle stehen in der Anleitung).
3. Tab "Actions" im Repo: der Bau laeuft automatisch (15-30 Min, grüner Haken).
4. Package auf Public stellen (Package settings -> Change visibility).
5. RunPod -> Endpoint en94vnzkv5mc3q -> Edit -> Container Image auf
   ghcr.io/DEIN-NAME/jessy-worker:latest aendern. Volume bleibt dran.
