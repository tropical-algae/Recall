# Consistent feature boundaries for the command-line test applications.
model_sources=(Recall/Core/*.swift Recall/Input/*.swift Recall/Audio/*.swift Recall/App/{Actions,ShortcutItem,AppModel,CommandIcons,CommandIconStore}.swift)
settings_sources=($model_sources Recall/App/Brand.swift Recall/Settings/*.swift Recall/Overlay/{CommandHUD,HUDSnapshot}.swift)
app_sources=($settings_sources Recall/App/RecallDelegate.swift Recall/Overlay/{InputPanel,OverlayController,OverlayStage,PanelMotion}.swift)
