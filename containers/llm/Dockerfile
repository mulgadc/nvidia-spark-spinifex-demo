# LLM image: Ollama with the model already pulled.
FROM debian:trixie-slim
COPY app/install/versions.env app/install/llm.sh /usr/local/lib/spark-demo/install/
RUN /usr/local/lib/spark-demo/install/llm.sh
USER ollama
ENV HOME=/var/lib/ollama OLLAMA_HOST=0.0.0.0:11434 OLLAMA_CONTEXT_LENGTH=4096 OLLAMA_KEEP_ALIVE=-1
EXPOSE 11434
ENTRYPOINT ["/usr/local/bin/ollama"]
CMD ["serve"]
