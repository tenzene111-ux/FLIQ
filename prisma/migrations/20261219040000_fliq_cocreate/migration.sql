-- FLIQ CO-CREATE: shared projects several creators edit together.

-- AlterTable
ALTER TABLE "Notification" ADD COLUMN     "coProjectId" TEXT;

-- CreateTable
CREATE TABLE "CoProject" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'active',
    "doc" JSONB NOT NULL DEFAULT '{}',
    "version" INTEGER NOT NULL DEFAULT 0,
    "videoId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "CoProject_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CoProjectMember" (
    "id" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "permission" TEXT NOT NULL,
    "creditRole" TEXT NOT NULL DEFAULT 'co_creator',
    "status" TEXT NOT NULL DEFAULT 'invited',
    "sharePct" INTEGER NOT NULL DEFAULT 0,
    "shareStatus" TEXT NOT NULL DEFAULT 'none',
    "invitedById" TEXT,
    "lastSeenAt" TIMESTAMP(3),
    "joinedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CoProjectMember_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CoProjectVersion" (
    "id" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "version" INTEGER NOT NULL,
    "doc" JSONB NOT NULL,
    "authorId" TEXT,
    "summary" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CoProjectVersion_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CoProjectComment" (
    "id" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "authorId" TEXT NOT NULL,
    "text" TEXT NOT NULL,
    "atSecond" DOUBLE PRECISION,
    "version" INTEGER NOT NULL,
    "resolved" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CoProjectComment_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CoProjectSuggestion" (
    "id" TEXT NOT NULL,
    "projectId" TEXT NOT NULL,
    "authorId" TEXT NOT NULL,
    "note" TEXT NOT NULL,
    "baseVersion" INTEGER NOT NULL,
    "doc" JSONB NOT NULL,
    "summary" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'pending',
    "decidedById" TEXT,
    "decidedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CoProjectSuggestion_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "CoProject_videoId_key" ON "CoProject"("videoId");

-- CreateIndex
CREATE INDEX "CoProject_ownerId_idx" ON "CoProject"("ownerId");

-- CreateIndex
CREATE INDEX "CoProjectMember_userId_idx" ON "CoProjectMember"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "CoProjectMember_projectId_userId_key" ON "CoProjectMember"("projectId", "userId");

-- CreateIndex
CREATE UNIQUE INDEX "CoProjectVersion_projectId_version_key" ON "CoProjectVersion"("projectId", "version");

-- CreateIndex
CREATE INDEX "CoProjectComment_projectId_createdAt_idx" ON "CoProjectComment"("projectId", "createdAt");

-- CreateIndex
CREATE INDEX "CoProjectSuggestion_projectId_status_idx" ON "CoProjectSuggestion"("projectId", "status");

-- AddForeignKey
ALTER TABLE "CoProject" ADD CONSTRAINT "CoProject_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CoProjectMember" ADD CONSTRAINT "CoProjectMember_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "CoProject"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CoProjectMember" ADD CONSTRAINT "CoProjectMember_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CoProjectVersion" ADD CONSTRAINT "CoProjectVersion_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "CoProject"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CoProjectComment" ADD CONSTRAINT "CoProjectComment_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "CoProject"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CoProjectSuggestion" ADD CONSTRAINT "CoProjectSuggestion_projectId_fkey" FOREIGN KEY ("projectId") REFERENCES "CoProject"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Live updates: when a project's edit, comments or suggestions change, each
-- active member gets a small "project changed" signal on their own private
-- channel (only ids; the app then reloads through the API).
CREATE OR REPLACE FUNCTION fliq_coproject_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  member RECORD;
  pid TEXT;
  what TEXT;
BEGIN
  IF TG_TABLE_NAME = 'CoProject' THEN
    pid := NEW.id;
    what := 'edit';
  ELSIF TG_TABLE_NAME = 'CoProjectComment' THEN
    pid := NEW."projectId";
    what := 'comment';
  ELSE
    pid := NEW."projectId";
    what := 'suggestion';
  END IF;
  FOR member IN
    SELECT "userId" FROM "CoProjectMember" WHERE "projectId" = pid AND status = 'active'
  LOOP
    PERFORM fliq_realtime_signal(member."userId", 'project',
      jsonb_build_object('projectId', pid, 'what', what));
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_coproject_signal ON "CoProject";
CREATE TRIGGER fliq_coproject_signal AFTER UPDATE OF version ON "CoProject"
  FOR EACH ROW WHEN (OLD.version IS DISTINCT FROM NEW.version)
  EXECUTE FUNCTION fliq_coproject_signal();

DROP TRIGGER IF EXISTS fliq_coproject_comment_signal ON "CoProjectComment";
CREATE TRIGGER fliq_coproject_comment_signal AFTER INSERT OR UPDATE ON "CoProjectComment"
  FOR EACH ROW EXECUTE FUNCTION fliq_coproject_signal();

DROP TRIGGER IF EXISTS fliq_coproject_suggestion_signal ON "CoProjectSuggestion";
CREATE TRIGGER fliq_coproject_suggestion_signal AFTER INSERT OR UPDATE ON "CoProjectSuggestion"
  FOR EACH ROW EXECUTE FUNCTION fliq_coproject_signal();

-- Only the servers read these tables (never the public Supabase API).
ALTER TABLE "CoProject" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CoProjectMember" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CoProjectVersion" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CoProjectComment" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CoProjectSuggestion" ENABLE ROW LEVEL SECURITY;
