FROM node:24-slim

ENV NODE_ENV=production \
    PROTOBOWL_QUESTIONS=/opt/protobowl/questions.jsonl.gz
WORKDIR /app

COPY package.json package-lock.json ./
COPY tools/package.json tools/package-lock.json tools/
RUN npm install

COPY . .
RUN mkdir -p /opt/protobowl \
  && cp data/questions.jsonl.gz /opt/protobowl/questions.jsonl.gz \
  && rm data/questions.jsonl.gz \
  && npm run build \
  && date -u +%Y-%m-%dT%H:%M:%SZ > build/.build-complete \
  && cp data/questions.sqlite /opt/protobowl/questions.sqlite \
  && rm -f data/questions.sqlite* \
  && chmod +x tools/docker-entrypoint.sh

ENV PROTOBOWL_DATA_DIR=/runtime \
    PORT=5566
EXPOSE 5566

ENTRYPOINT ["./tools/docker-entrypoint.sh"]
