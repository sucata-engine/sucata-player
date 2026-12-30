package common

ASSETS_MAGIC :: "SCTA"
ASSETS_VERSION :: 2
ASSETS_HEADLESS_ENTRY :: ".sucata/headless"

Asset_Entry :: struct {
	path:       string,
	cache:      []byte `json:"-"`,
	size:       int,
	offset:     int,
	raw_size:   int,
	compressed: bool,
	width:      int,
	height:     int,
}

Asset_Archive :: struct {
	entries:        []Asset_Entry,
	path:           string,
	version:        int,
	payload_offset: int,
}
