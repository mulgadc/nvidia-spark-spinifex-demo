# Web image: Flask under gunicorn on port 80.
FROM debian:trixie-slim
COPY app/install/web.sh app/install/entrypoint.sh /usr/local/lib/spark-demo/install/
RUN /usr/local/lib/spark-demo/install/web.sh
COPY app/web/app.py /opt/spark-demo/app.py
WORKDIR /opt/spark-demo
EXPOSE 80
ENTRYPOINT ["/usr/local/lib/spark-demo/install/entrypoint.sh"]
CMD ["gunicorn", "--bind", "0.0.0.0:80", "--workers", "3", "--threads", "4", "--timeout", "120", "app:app"]
