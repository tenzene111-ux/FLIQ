-- CreateTable
CREATE TABLE "Credential" (
    "id" TEXT NOT NULL,
    "holderId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "detail" TEXT,
    "claims" JSONB NOT NULL DEFAULT '{}',
    "issuer" TEXT NOT NULL,
    "issuedById" TEXT,
    "status" TEXT NOT NULL DEFAULT 'pending',
    "visibility" TEXT NOT NULL DEFAULT 'private',
    "code" TEXT NOT NULL,
    "signature" TEXT,
    "sourceKey" TEXT,
    "issuedAt" TIMESTAMP(3),
    "expiresAt" TIMESTAMP(3),
    "revokedAt" TIMESTAMP(3),
    "revokedReason" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Credential_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CredentialAsk" (
    "id" TEXT NOT NULL,
    "credentialId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'waiting',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CredentialAsk_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CredentialVouch" (
    "id" TEXT NOT NULL,
    "credentialId" TEXT NOT NULL,
    "voucherId" TEXT NOT NULL,
    "relation" TEXT NOT NULL,
    "note" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CredentialVouch_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ProofShare" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "token" TEXT NOT NULL,
    "label" TEXT,
    "credentialIds" TEXT[],
    "includeCollabs" BOOLEAN NOT NULL DEFAULT false,
    "expiresAt" TIMESTAMP(3),
    "revokedAt" TIMESTAMP(3),
    "views" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ProofShare_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ProofFlag" (
    "id" TEXT NOT NULL,
    "credentialId" TEXT NOT NULL,
    "reason" TEXT NOT NULL,
    "detail" TEXT,
    "reporterId" TEXT,
    "status" TEXT NOT NULL DEFAULT 'open',
    "decidedById" TEXT,
    "decidedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ProofFlag_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ProofSettings" (
    "userId" TEXT NOT NULL,
    "showOnProfile" BOOLEAN NOT NULL DEFAULT true,
    "collabVisibility" TEXT NOT NULL DEFAULT 'private',

    CONSTRAINT "ProofSettings_pkey" PRIMARY KEY ("userId")
);

-- CreateIndex
CREATE UNIQUE INDEX "Credential_code_key" ON "Credential"("code");

-- CreateIndex
CREATE INDEX "Credential_holderId_status_idx" ON "Credential"("holderId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "Credential_holderId_sourceKey_key" ON "Credential"("holderId", "sourceKey");

-- CreateIndex
CREATE INDEX "CredentialAsk_userId_status_idx" ON "CredentialAsk"("userId", "status");

-- CreateIndex
CREATE UNIQUE INDEX "CredentialAsk_credentialId_userId_key" ON "CredentialAsk"("credentialId", "userId");

-- CreateIndex
CREATE INDEX "CredentialVouch_voucherId_createdAt_idx" ON "CredentialVouch"("voucherId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "CredentialVouch_credentialId_voucherId_key" ON "CredentialVouch"("credentialId", "voucherId");

-- CreateIndex
CREATE UNIQUE INDEX "ProofShare_token_key" ON "ProofShare"("token");

-- CreateIndex
CREATE INDEX "ProofShare_ownerId_idx" ON "ProofShare"("ownerId");

-- CreateIndex
CREATE INDEX "ProofFlag_status_idx" ON "ProofFlag"("status");

-- AddForeignKey
ALTER TABLE "Credential" ADD CONSTRAINT "Credential_holderId_fkey" FOREIGN KEY ("holderId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CredentialAsk" ADD CONSTRAINT "CredentialAsk_credentialId_fkey" FOREIGN KEY ("credentialId") REFERENCES "Credential"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CredentialVouch" ADD CONSTRAINT "CredentialVouch_credentialId_fkey" FOREIGN KEY ("credentialId") REFERENCES "Credential"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CredentialVouch" ADD CONSTRAINT "CredentialVouch_voucherId_fkey" FOREIGN KEY ("voucherId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ProofShare" ADD CONSTRAINT "ProofShare_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ProofFlag" ADD CONSTRAINT "ProofFlag_credentialId_fkey" FOREIGN KEY ("credentialId") REFERENCES "Credential"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ProofSettings" ADD CONSTRAINT "ProofSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Only the servers read these tables (row level security, no policies).
ALTER TABLE "Credential" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CredentialAsk" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CredentialVouch" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ProofShare" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ProofFlag" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ProofSettings" ENABLE ROW LEVEL SECURITY;
