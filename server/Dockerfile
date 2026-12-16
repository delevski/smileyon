FROM node:22-slim AS build
WORKDIR /app
COPY package.json ./
RUN npm install
COPY . .
RUN npx next build
FROM node:22-slim
WORKDIR /app
COPY --from=build /app/out ./out
COPY server.js ./
COPY pay.js ./
ENV NODE_ENV=production
CMD ["node","server.js"]
