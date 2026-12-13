# Vision image: PyTorch with CUDA, Ultralytics YOLO and its weights, and the worker.
FROM debian:trixie-slim
COPY app/install/versions.env app/install/vision.sh app/install/entrypoint.sh /usr/local/lib/spark-demo/install/
RUN /usr/local/lib/spark-demo/install/vision.sh
COPY app/vision/worker.py /opt/spark-demo/worker.py
WORKDIR /opt/spark-demo
ENV YOLO_MODEL=yolo11n.pt YOLO_CONFIG_DIR=/opt/spark-demo/.config
ENTRYPOINT ["/usr/local/lib/spark-demo/install/entrypoint.sh"]
CMD ["/opt/spark-demo/venv/bin/python", "-u", "/opt/spark-demo/worker.py"]
