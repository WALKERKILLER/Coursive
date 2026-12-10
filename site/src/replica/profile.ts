// The replica's profile: the maintainer's own nickname, avatar and frame, as
// set in their Coursive (UserProfile in app/lib/core/profile.dart). The avatar
// is a local copy, so the page loads nothing from the original image host.
export { default as avatar } from '../assets/profile/avatar.webp?url';
export const PROFILE = { nickname: 'WALKERKILLER', frame: 'cookie9' } as const;
