# 0174. A converted highlight set keeps its module ID

On 2026-12-12 the owner chose a nullable `highlight_sets.module_id` in UserData
so the phone can copy each set's module ID during conversion and keep its
published name even without a sync record. A source's record and then the
server's copy take precedence, since publishing under a second name would
duplicate the set. Pending the owner's answer to question 12, the default is
for sync to leave the column untouched, so a set arriving on the Mac has
`NULL` there and a second server can use its own name.
