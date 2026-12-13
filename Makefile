# Build and publish the demo AMI (EC2 mode) and the app images (ECS and EKS modes).
# Both run app/install/*.sh, so the three modes run the same packages and models.

VERSION ?= v1
REGISTRY ?= ghcr.io/mulgadc/spark-demo
IMAGES := llm vision web

.PHONY: images push-images ami

# Build the arm64 app images on this host.
images:
	for i in $(IMAGES); do \
		docker build --platform linux/arm64 -f containers/$$i/Dockerfile -t $(REGISTRY)-$$i:$(VERSION) . || exit 1; \
	done

# Push them. First run: docker login ghcr.io, then make each package public on GitHub.
push-images: images
	for i in $(IMAGES); do docker push $(REGISTRY)-$$i:$(VERSION) || exit 1; done

# Build the demo AMI in ./build (arm64 host with KVM and libguestfs).
ami:
	VERSION=$(VERSION) ./ami/build.sh
