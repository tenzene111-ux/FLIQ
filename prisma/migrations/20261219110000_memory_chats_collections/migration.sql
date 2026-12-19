-- AlterTable
ALTER TABLE "MemorySettings" ADD COLUMN     "chatIds" TEXT[] DEFAULT ARRAY[]::TEXT[];
ALTER TABLE "MemorySettings" ALTER COLUMN "sources" SET DEFAULT ARRAY['liked', 'saved', 'watched', 'posted', 'comment', 'collection']::TEXT[];

-- Existing settings: collections join the default sources.
UPDATE "MemorySettings" SET "sources" = array_append("sources", 'collection') WHERE NOT ('collection' = ANY("sources"));
