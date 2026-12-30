import path from "path-browserify";

export const {
	basename,
	delimiter,
	dirname,
	extname,
	format,
	isAbsolute,
	join,
	normalize,
	parse,
	relative,
	resolve,
	sep,
} = path;
export const posix = path;
// Pi joins one Windows path while it loads and uses win32 for nothing else
// here. It must differ from posix: Pi compares the two to detect Windows.
export const win32 = { ...path };
export default { ...path, posix, win32 };
