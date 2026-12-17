import Foundation

/// What each model is told. Pure.
enum TranslatePrompt {
    /// TranslateGemma's chat format, written out as its chat template
    /// writes it for one text message, so no template engine is needed.
    /// "<bos>" is the special token: tokenized with special tokens parsed.
    static func gemma(_ text: String, from source: TranslateLanguage, to target: TranslateLanguage) -> String {
        let src = source.promptName, tgt = target.promptName
        return "<bos><start_of_turn>user\n"
            + "You are a professional \(src) (\(source.code)) to \(tgt) (\(target.code)) translator. "
            + "Your goal is to accurately convey the meaning and nuances of the original \(src) text while adhering to \(tgt) grammar, vocabulary, and cultural sensitivities.\n"
            + "Produce only the \(tgt) translation, without any additional explanations or commentary. "
            + "Please translate the following \(src) text into \(tgt):\n\n\n"
            + text.trimmingCharacters(in: .whitespacesAndNewlines)
            + "<end_of_turn>\n<start_of_turn>model\n"
    }

    /// For a text model on oMLX: the instructions, and the take as the
    /// message.
    static func chat(_ text: String, from source: TranslateLanguage, to target: TranslateLanguage) -> RewriteTask {
        RewriteTask(
            instructions: """
                Translate the user's dictated text from \(source.promptName) to \(target.promptName). \
                Keep every name, number, date, email address and technical term exactly as written. \
                Keep questions as questions and keep every negation. \
                Reply with the translation only: no notes, no quotes, no explanation.
                """,
            message: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// How many tokens the model may write for an input of `count`: room
    /// for a language that needs three times as many, and a ceiling on one
    /// that will not stop.
    static func maxTokens(input count: Int) -> Int { count * 3 + 64 }
}
