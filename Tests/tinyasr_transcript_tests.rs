#[cfg(test)]
mod transcript_tests {
    use super::*;

    fn word(text: &str, join: bool) -> Word {
        Word { text: text.into(), start: 0.0, end: 1.0, join }
    }

    #[test]
    fn commits_append_and_partials_replace_only_volatile_text() {
        let mut transcript = Transcript::default();
        assert_eq!(transcript.update(), None);
        transcript.apply(vec![Event::Commit(vec![word("Hello", false)])]);
        assert_eq!(transcript.update().as_deref(), Some(r#"{"committed":"Hello","volatile":""}"#));
        transcript.apply(vec![Event::Partial {
            open: vec![word("world", false)], tail: vec![word("!", true)],
        }]);
        assert_eq!(transcript.committed, "Hello");
        assert_eq!(transcript.volatile, "world!");
        transcript.apply(vec![Event::Commit(vec![word("world", false), word("!", true)])]);
        assert_eq!(transcript.update().as_deref(), Some(r#"{"committed":"Hello world!","volatile":""}"#));
        assert_eq!(transcript.update(), None);
    }

    #[cfg(tinyasr_replace)]
    #[test]
    fn replacement_rewrites_all_committed_words_and_clears_partials() {
        let mut transcript = Transcript::default();
        transcript.apply(vec![
            Event::Commit(vec![word("old", false)]),
            Event::Partial { open: vec![word("draft", false)], tail: vec![] },
            Event::Replace(vec![word("New", false), word("words", false), word("!", true)]),
        ]);
        assert_eq!(transcript.update().as_deref(), Some(r#"{"committed":"New words!","volatile":""}"#));
        transcript.apply(vec![Event::Replace(vec![])]);
        assert_eq!(transcript.update().as_deref(), Some(r#"{"committed":"","volatile":""}"#));
    }

    #[cfg(tinyasr_replace)]
    #[test]
    fn same_length_replacement_still_emits_an_update() {
        let mut transcript = Transcript::default();
        transcript.apply(vec![Event::Commit(vec![word("old", false)])]);
        assert!(transcript.update().is_some());
        transcript.apply(vec![Event::Replace(vec![word("new", false)])]);
        assert_eq!(transcript.update().as_deref(), Some(r#"{"committed":"new","volatile":""}"#));
        assert_eq!(transcript.update(), None);
        transcript.apply(vec![Event::Commit(vec![word("words", false)])]);
        assert_eq!(transcript.committed, "new words");
    }
}
