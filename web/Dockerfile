# Built from the repository root: `docker compose -f web/compose.yml build`.
FROM swift:6.4-bookworm AS paio
WORKDIR /src
COPY macos/Package.swift ./
COPY macos/Sources/PopAllInOneAgentWire Sources/PopAllInOneAgentWire
COPY macos/Sources/PopAllInOnePluginKit Sources/PopAllInOnePluginKit
COPY macos/Sources/PopPluginTool Sources/PopPluginTool
RUN swift build -c release --product paio --static-swift-stdlib \
    && install -s .build/release/paio /usr/local/bin/paio

FROM node:26-bookworm-slim
COPY --from=paio /usr/local/bin/paio /usr/local/bin/paio
WORKDIR /app
COPY web/ ./
COPY CHANGELOG.md CHANGELOG.zh-CN.md macos/Sources/PopAllInOneCore/Plugins/PluginGuide.md macos/Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md docs/
COPY Plugins/ plugins/
# The socket volume takes its owner from here.
RUN mkdir -p /run/signer && chown node:node /run/signer
ENV NODE_ENV=production
USER node
EXPOSE 8080
CMD ["node", "server.js"]
