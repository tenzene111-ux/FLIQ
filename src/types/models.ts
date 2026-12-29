export interface UserBrief {
  id: string;
  username: string;
  displayName: string;
  bio: string;
  avatarUrl: string | null;
  isVerified: boolean;
  isCreator: boolean;
  isPrivate: boolean;
}

export interface CaptionSegment {
  start: number;
  end: number;
  text: string;
}

export interface SoundDTO {
  id: string;
  title: string;
  artist: string;
  coverUrl: string;
  audioUrl: string;
  duration: number;
  isOriginal: boolean;
}

export interface VideoDTO {
  id: string;
  caption: string;
  postType: string;
  videoUrl: string | null;
  hlsUrl?: string | null;
  /** Shown in this feed slot as a paid promotion */
  promoted?: boolean;
  photos: string[];
  thumbnailUrl: string;
  duration: number;
  aspectRatio: string;
  privacy: string;
  allowComments: boolean;
  allowDuet: boolean;
  allowStitch: boolean;
  allowDownload: boolean;
  allowSoundReuse: boolean;
  allowReuse: boolean;
  captions: CaptionSegment[] | null;
  isPinned: boolean;
  location: string | null;
  status: string;
  scheduledFor?: string | null;
  playlist?: { id: string; name: string } | null;
  createdAt: string;
  user: UserBrief;
  sound: SoundDTO | null;
  duetOf: { id: string; user: UserBrief } | null;
  stitchOf: { id: string; user: UserBrief } | null;
  hashtags: string[];
  counts: {
    views: number;
    likes: number;
    comments: number;
    shares: number;
    saves: number;
    reposts: number;
  };
  viewer: {
    isLiked: boolean;
    isSaved: boolean;
    isReposted: boolean;
    isFollowingAuthor: boolean;
  };
}

export interface CommentDTO {
  id: string;
  videoId: string;
  parentId: string | null;
  text: string;
  photoUrl?: string | null;
  sticker?: string | null;
  isDeleted: boolean;
  isPinned: boolean;
  createdAt: string;
  user: UserBrief;
  likeCount: number;
  replyCount: number;
  isLiked: boolean;
}
