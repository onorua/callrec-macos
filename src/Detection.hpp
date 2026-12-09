#pragma once
#include <string>

namespace callrec {
constexpr unsigned input = 1, output = 2;
inline bool duplex(unsigned flags) { return (flags & (input | output)) == (input | output); }
// Called only for existing sessions. Browser titles are a start gate, not a stop gate.
struct Grace {
    double missingSince = -1;
    bool expired(bool present, double now) {
        if (present) missingSince = -1;
        else if (missingSince < 0) missingSince = now;
        return missingSince >= 0 && now - missingSince >= 5;
    }
};
inline bool browser(const std::string &id) { // lowercased bundle identifier
    for (auto base : {"com.apple.safari", "com.google.chrome", "org.mozilla.firefox", "org.mozilla.nightly",
                      "org.chromium.chromium", "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi.vivaldi",
                      "com.operasoftware.opera", "company.thebrowser.browser", "app.zen-browser.zen"}) {
        if (id == base || id.rfind(std::string(base) + ".", 0) == 0) return true;
    }
    return id == "com.apple.safaritechnologypreview";
}
inline std::string service(const std::string &lowerTitle) {
    for (auto key : {"meet", "jitsi", "whatsapp", "zoom"})
        if (lowerTitle.find(key) != std::string::npos) return key;
    return {};
}
}
