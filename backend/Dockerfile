# FLIQ API container. Built from the repository root, because the API shares
# the website's database design (prisma/schema.prisma):
#   docker build -f backend/Dockerfile -t fliq-api .
FROM node:22-slim AS build
RUN apt-get update -qq && apt-get install -y -qq openssl >/dev/null && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY prisma/schema.prisma prisma/schema.prisma
COPY backend/package.json backend/package-lock.json backend/
WORKDIR /app/backend
RUN npm ci --ignore-scripts
COPY backend/ ./
RUN npm run prisma:generate && npm run build && npm prune --omit=dev

FROM node:22-slim
RUN apt-get update -qq && apt-get install -y -qq openssl ca-certificates >/dev/null && rm -rf /var/lib/apt/lists/*
WORKDIR /app/backend
ENV NODE_ENV=production PORT=8080
COPY --from=build /app/backend/package.json ./
COPY --from=build /app/backend/node_modules ./node_modules
COPY --from=build /app/backend/dist ./dist
USER node
EXPOSE 8080
CMD ["node", "dist/main.js"]
