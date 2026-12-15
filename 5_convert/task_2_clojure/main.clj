(require '[clojure.string :as str])
(import '(java.nio.file Files Paths LinkOption CopyOption)
        '(java.nio.file.attribute FileAttribute)
        '(java.nio.charset StandardCharsets CodingErrorAction))

(defn fail [line message]
  (throw (ex-info (str "Line " line ": " message) {})))

(defn read-utf8 [path]
  (let [decoder (doto (.newDecoder StandardCharsets/UTF_8)
                  (.onMalformedInput CodingErrorAction/REPORT)
                  (.onUnmappableCharacter CodingErrorAction/REPORT))
        bytes (Files/readAllBytes (Paths/get path (make-array String 0)))
        text (str (.decode decoder (java.nio.ByteBuffer/wrap bytes)))]
    (if (str/starts-with? text "\uFEFF") (subs text 1) text)))

(defn xml-text? [text]
  (every? (fn [cp] (or (= cp 9) (= cp 10) (= cp 13)
                       (<= 32 cp 55295) (<= 57344 cp 65533) (<= 65536 cp 1114111)))
          (.toArray (.codePoints text))))

(defn parse-properties [text]
  (loop [lines (map-indexed vector (str/split text #"\r\n|\n|\r" -1))
         seen #{} entries []]
    (if (empty? lines)
      entries
      (let [[index line] (first lines)
            number (inc index)]
        (if (or (str/blank? line) (str/starts-with? (str/triml line) "#"))
          (recur (rest lines) seen entries)
          (let [separator (.indexOf line "=")]
            (when (neg? separator) (fail number "missing = separator"))
            (let [key (subs line 0 separator)
                  value (subs line (inc separator))]
              (when-not (re-matches #"[A-Za-z0-9._-]+" key) (fail number "invalid key"))
              (when (contains? seen key) (fail number "duplicate key"))
              (when-not (xml-text? value) (fail number "character forbidden by XML 1.0"))
              (recur (rest lines) (conj seen key) (conj entries [key value])))))))))

(defn escape-xml [text]
  (str/escape text {\& "&amp;" \< "&lt;" \> "&gt;" \" "&quot;" \' "&apos;"}))

(defn build-xml [entries]
  (str "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<properties>\n"
       (apply str (for [[key value] entries]
                    (str "  <entry key=\"" (escape-xml key) "\">"
                         (escape-xml value) "</entry>\n")))
       "</properties>\n"))

(defn save-new [path text]
  (let [target (.toAbsolutePath (Paths/get path (make-array String 0)))
        parent (.getParent target)]
    (when (Files/exists target (make-array LinkOption 0))
      (throw (ex-info "Output already exists; choose a new file name" {})))
    (when-not (Files/isDirectory parent (make-array LinkOption 0))
      (throw (ex-info "Output directory does not exist" {})))
    (let [temporary (Files/createTempFile parent "properties-" ".tmp" (make-array FileAttribute 0))]
      (try
        (Files/write temporary (.getBytes text StandardCharsets/UTF_8) (make-array java.nio.file.OpenOption 0))
        (Files/move temporary target (make-array CopyOption 0))
        (finally (Files/deleteIfExists temporary))))))

(defn main [args]
  (if (= args ["--help"])
    (println "Usage: clojure main.clj <input.properties> <output.xml>")
    (do
      (when-not (= (count args) 2) (throw (ex-info "Use --help for arguments" {})))
      (let [[input output] args
            entries (parse-properties (read-utf8 input))]
        (save-new output (build-xml entries))
        (println (str "Saved: " output "; entries: " (count entries)))))))

(try
  (main (vec *command-line-args*))
  (catch Exception error
    (binding [*out* *err*] (println (str "Error: " (.getMessage error))))
    (System/exit 2)))
