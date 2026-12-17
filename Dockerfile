# Draftborn relay server: Godot (headless) running server/relay.gd
FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends wget unzip ca-certificates libfontconfig1 \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /opt/godot
RUN wget -q https://github.com/godotengine/godot-builds/releases/download/4.8-stable/Godot_v4.8-stable_linux.x86_64.zip \
 && unzip -q Godot_v4.8-stable_linux.x86_64.zip && rm Godot_v4.8-stable_linux.x86_64.zip \
 && mv Godot_v4.8-stable_linux.x86_64 godot && chmod +x godot
WORKDIR /app
COPY project.godot relay.gd ./
ENV PORT=10000
EXPOSE 10000
CMD ["/opt/godot/godot", "--headless", "--path", "/app", "--script", "res://relay.gd"]
