# Dogecoin Docker
Docker wrapper using Nix as a builder.

## Quick Start
export DOCKER_TAG=YOURDOCKERHUB
docker build -t $DOCKER_TAG .
docker push $DOCKER_TAG
