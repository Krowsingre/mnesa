# Stage 0 probe

A throwaway test app that measures iOS notification behavior before Mnesa is built. It is not the Mnesa app and shares no code with it.

`.github/workflows/stage0.yml` builds it, runs it in an iPhone simulator and uploads the raw results. Simulator results do not prove background delivery on a physical iPhone.
