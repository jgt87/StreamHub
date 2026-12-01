```text
ACTION retrieve sharepoint
ONE QUESTION IN ONE SENTENCE
```
the helper program searches the user's work files with the user's own access and sends you the best text extracts with their addresses (at most 10). Sources: sharepoint (default), onedrive, or connectors. Use it when the task needs the exact wording or numbers of a work document (a policy, a price list, a specification); one question per block, at most 1500 characters. An optional last line `filter: KQL` narrows it (FileExtension:docx, Path:"https://contoso.sharepoint.com/sites/HR", LastModifiedTime>2026-01-01). Extracts are parts of files, not whole files: cite the address of what you use, and never write data you did not read into a file.
