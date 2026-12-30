// Generated from the daemon's Go types by contracts_test.go. Do not edit.
// cd daemon && go test ./internal/server -run TestClientContracts -update-contracts

export interface UiDocument {
	card_id: string;
	page: number;
}

export interface UiPlayer {
	lecture_id: string;
	position_ms: number;
	playing: boolean;
}

export interface LeasedView {
	page: string;
	foreground: boolean;
	course_id?: string;
	lecture_id?: string;
	note_id?: string;
	canvas_id?: string;
	selected_cards?: string[];
	selected_strokes?: number;
	document?: UiDocument;
	viewport?: number[];
	player?: UiPlayer;
	epoch: string;
}

export interface UiSnapshot {
	state: string;
	views: LeasedView[];
}

export interface UiCommandRequest {
	request_id: string;
	expected_epoch?: string;
	op: any;
}

export interface UiOutcome {
	state: string;
	reason?: string;
	views?: LeasedView[];
	values?: any;
}

export interface LectureMaterials {
	id: string;
	title: string;
	date?: string;
	canvas_id?: string;
	duration_s?: number;
	here: Record<string, number>;
	downloads?: string[];
}

export interface LocalMaterial {
	path: string;
	folder_path?: string;
	name: string;
	kind: string;
	role?: string;
	file_type?: string;
	lecture_id?: string;
	note_id?: string;
	bytes?: number;
	modified?: number;
	here: boolean;
	pages?: number;
	images?: number;
	segments?: number;
	duration_s?: number;
	parse?: string;
	uses: string[];
}

export interface LocalMaterials {
	course_id: string;
	course: string;
	folder: string;
	lectures: LectureMaterials[];
	items: LocalMaterial[];
	total: number;
	next_offset?: number;
}
